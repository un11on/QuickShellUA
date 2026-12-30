//! Native interactive desktop backend (`qsua desktop ...`) for QuickShellUA.
//!
//! Features:
//! - Cross-distro XDG Desktop directory resolution (`XDG_DESKTOP_DIR`, `user-dirs.dirs`,
//!   `xdg-user-dir DESKTOP`, fallback `$HOME/Desktop`).
//! - Zero-CPU-idle Linux `inotify` watcher (`poll(..., -1)`).
//! - Strict path traversal defense (every operation locked to direct children of DESKTOP_DIR).
//! - Freedesktop Trash specification (`~/.local/share/Trash/{files,info}`) with `gio`/`kioclient`
//!   cross-filesystem fallback; permanent deletion requires explicit `--confirm`.
//! - Wayland `text/uri-list` clipboard interoperability (`wl-copy` / `wl-paste`) with Dolphin/Thunar.

use serde::{Deserialize, Serialize};
use serde_json::json;
use std::env;
use std::ffi::CString;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

const MAX_THUMB_BYTES: u64 = 25 * 1024 * 1024;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopEntryItem {
    pub name: String,
    pub display_name: String,
    pub path: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub is_desktop_entry: bool,
    pub is_hidden: bool,
    pub is_image: bool,
    pub size: u64,
    pub mtime: i64,
    pub mime_type: String,
    pub icon_name: String,
    pub icon_glyph: String,
    pub thumb_path: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopStatInfo {
    pub ok: bool,
    pub name: String,
    pub display_name: String,
    pub path: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub link_target: String,
    pub size: u64,
    pub item_count: usize,
    pub mode_octal: String,
    pub mode_symbolic: String,
    pub mtime: i64,
    pub mime_type: String,
    pub icon_name: String,
    pub icon_glyph: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct ClipboardMeta {
    mode: String, // "copy" | "cut"
    paths: Vec<String>,
}

// ============================================================================
// XDG Desktop directory resolution & strict path validation
// ============================================================================

fn home_dir() -> PathBuf {
    env::var("HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn xdg_config_home() -> PathBuf {
    env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"))
}

fn xdg_data_home() -> PathBuf {
    env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local").join("share"))
}

fn runtime_clip_meta_path() -> PathBuf {
    let base = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(env::temp_dir);
    base.join("qsua-desktop-clip.json")
}

pub fn resolve_desktop_dir(override_dir: Option<&str>) -> PathBuf {
    if let Some(ov) = override_dir {
        let trimmed = ov.trim();
        if !trimmed.is_empty() {
            return PathBuf::from(trimmed);
        }
    }
    let home = home_dir();
    if let Ok(env_desk) = env::var("XDG_DESKTOP_DIR") {
        let t = env_desk.trim();
        if !t.is_empty() {
            let p = PathBuf::from(t.replace("$HOME", &home.to_string_lossy()));
            if p != home {
                return p;
            }
        }
    }

    // Parse ~/.config/user-dirs.dirs directly (fast, zero subprocesses)
    let user_dirs = xdg_config_home().join("user-dirs.dirs");
    if let Ok(content) = fs::read_to_string(&user_dirs) {
        let mut found: Option<PathBuf> = None;
        for line in content.lines() {
            let t = line.trim();
            if let Some(rest) = t.strip_prefix("XDG_DESKTOP_DIR=") {
                let unquoted = rest.trim().trim_matches('"').trim_matches('\'');
                let expanded = unquoted.replace("$HOME", &home.to_string_lossy());
                if !expanded.is_empty() {
                    let p = PathBuf::from(expanded);
                    if p != home {
                        found = Some(p);
                    }
                }
            }
        }
        if let Some(p) = found {
            return p;
        }
    }

    // Fallback to `xdg-user-dir DESKTOP`
    if let Ok(out) = Command::new("xdg-user-dir")
        .arg("DESKTOP")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    {
        if out.status.success() {
            let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !s.is_empty() {
                let p = PathBuf::from(&s);
                if p != home {
                    return p;
                }
            }
        }
    }

    home.join("Desktop")
}

/// Validates that `name` is a single safe filename with zero path traversal or control chars.
pub fn validate_entry_name(name: &str) -> Result<String, String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err("empty filename".to_string());
    }
    if trimmed == "." || trimmed == ".." {
        return Err(format!("invalid filename: '{trimmed}'"));
    }
    if trimmed.len() > 255 {
        return Err("filename too long (max 255 bytes)".to_string());
    }
    if trimmed.contains('/') || trimmed.contains('\\') || trimmed.contains('\0') {
        return Err(format!("path separator not allowed in '{trimmed}'"));
    }
    if trimmed.chars().any(|c| (c as u32) < 0x20) {
        return Err("control characters not allowed in filename".to_string());
    }
    Ok(trimmed.to_string())
}

pub fn safe_desktop_child(base: &Path, name: &str) -> Result<PathBuf, String> {
    let clean = validate_entry_name(name)?;
    let full = base.join(&clean);
    if full.parent() != Some(base) {
        return Err("path escapes desktop directory".to_string());
    }
    Ok(full)
}

/// Picks a non-colliding filename inside `base`, preserving extension for files.
pub fn unique_entry_name_from(
    base: &Path,
    desired: &str,
    is_dir: bool,
    start_idx: usize,
) -> Result<String, String> {
    let clean = validate_entry_name(desired)?;
    if !base.join(&clean).exists() && fs::symlink_metadata(base.join(&clean)).is_err() {
        return Ok(clean);
    }

    let (stem, ext) = if is_dir {
        (clean.as_str(), "")
    } else if let Some(dot) = clean.rfind('.') {
        if dot > 0 && dot < clean.len() - 1 {
            (&clean[..dot], &clean[dot..])
        } else {
            (clean.as_str(), "")
        }
    } else {
        (clean.as_str(), "")
    };

    for idx in start_idx..=9999 {
        let cand = format!("{stem} ({idx}){ext}");
        let p = base.join(&cand);
        if !p.exists() && fs::symlink_metadata(&p).is_err() {
            return Ok(cand);
        }
    }
    Err("could not allocate unique filename".to_string())
}

pub fn unique_entry_name(base: &Path, desired: &str, is_dir: bool) -> Result<String, String> {
    unique_entry_name_from(base, desired, is_dir, 2)
}

// ============================================================================
// .desktop parsing, MIME & icon inference, mode formatting
// ============================================================================

#[derive(Debug, Clone, Default)]
pub struct ParsedDesktopEntry {
    pub name: String,
    pub icon: String,
    pub exec: String,
    pub terminal: bool,
}

pub fn parse_desktop_entry_str(content: &str) -> ParsedDesktopEntry {
    let mut out = ParsedDesktopEntry::default();
    let mut in_main = false;
    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            in_main = line == "[Desktop Entry]";
            continue;
        }
        if !in_main {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else {
            continue;
        };
        let key = k.trim();
        let val = v.trim();
        match key {
            "Name" if out.name.is_empty() => out.name = val.to_string(),
            "Icon" if out.icon.is_empty() => out.icon = val.to_string(),
            "Exec" if out.exec.is_empty() => out.exec = strip_desktop_exec_codes(val),
            "Terminal" => out.terminal = val.eq_ignore_ascii_case("true"),
            _ => {}
        }
    }
    out
}

fn strip_desktop_exec_codes(exec: &str) -> String {
    let mut parts = Vec::new();
    for tok in exec.split_whitespace() {
        if matches!(
            tok,
            "%f" | "%F" | "%u" | "%U" | "%d" | "%D" | "%n" | "%N" | "%i" | "%c" | "%k" | "%v" | "%m"
        ) {
            continue;
        }
        parts.push(tok.replace("%%", "%"));
    }
    parts.join(" ")
}

fn infer_mime_and_icon(name: &str, is_dir: bool, is_exec: bool) -> (&'static str, &'static str, &'static str, bool) {
    if is_dir {
        return ("inode/directory", "folder", "󰉋", false);
    }
    let ext = Path::new(name)
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    match ext.as_str() {
        "png" => ("image/png", "image-x-generic", "󰋩", true),
        "jpg" | "jpeg" => ("image/jpeg", "image-x-generic", "󰋩", true),
        "webp" => ("image/webp", "image-x-generic", "󰋩", true),
        "bmp" => ("image/bmp", "image-x-generic", "󰋩", true),
        "gif" => ("image/gif", "image-x-generic", "󰋩", true),
        "svg" => ("image/svg+xml", "image-x-generic", "󰋩", true),
        "mp4" | "mkv" | "webm" | "mov" | "avi" => ("video/mp4", "video-x-generic", "󰕧", false),
        "mp3" | "flac" | "ogg" | "wav" | "opus" | "m4a" => ("audio/mpeg", "audio-x-generic", "󰝚", false),
        "pdf" => ("application/pdf", "application-pdf", "󰈦", false),
        "zip" | "tar" | "gz" | "xz" | "zst" | "7z" | "rar" | "bz2" => ("application/zip", "package-x-generic", "󰀼", false),
        "sh" | "bash" | "zsh" | "fish" => ("application/x-shellscript", "text-x-script", "󰆍", false),
        "py" => ("text/x-python", "text-x-script", "󰌠", false),
        "rs" => ("text/x-rust", "text-x-generic", "󱘗", false),
        "js" | "ts" | "jsx" | "tsx" | "qml" | "json" | "toml" | "yaml" | "yml" | "lua" | "c" | "cpp" | "h" | "go" | "html" | "css" => {
            ("text/plain", "text-x-generic", "󰈮", false)
        }
        "md" | "txt" | "log" | "csv" => ("text/plain", "text-x-generic", "󰈙", false),
        "doc" | "docx" | "odt" | "rtf" => ("application/vnd.oasis.opendocument.text", "x-office-document", "󰈙", false),
        "xls" | "xlsx" | "ods" => ("application/vnd.oasis.opendocument.spreadsheet", "x-office-spreadsheet", "󰈛", false),
        "desktop" => ("application/x-desktop", "application-x-executable", "󰀻", false),
        "appimage" | "exe" | "bin" => ("application/x-executable", "application-x-executable", "󰆍", false),
        _ if is_exec => ("application/x-executable", "application-x-executable", "󰆍", false),
        _ => ("application/octet-stream", "text-x-generic", "󰈔", false),
    }
}

fn format_mode_symbolic(mode: u32, is_dir: bool, is_symlink: bool) -> String {
    let mut s = String::with_capacity(10);
    s.push(if is_symlink {
        'l'
    } else if is_dir {
        'd'
    } else {
        '-'
    });
    let bits = [
        (0o400, 'r'),
        (0o200, 'w'),
        (0o100, 'x'),
        (0o040, 'r'),
        (0o020, 'w'),
        (0o010, 'x'),
        (0o004, 'r'),
        (0o002, 'w'),
        (0o001, 'x'),
    ];
    for (mask, ch) in bits {
        s.push(if (mode & mask) != 0 { ch } else { '-' });
    }
    s
}

// ============================================================================
// List & Stat
// ============================================================================

pub fn list_desktop(dir: &Path, show_hidden: bool) -> Result<Vec<DesktopEntryItem>, String> {
    if !dir.exists() {
        return Ok(Vec::new());
    }
    let rd = fs::read_dir(dir).map_err(|e| format!("read_dir failed: {e}"))?;
    let mut items = Vec::new();

    for entry in rd.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if name.is_empty() || name == "." || name == ".." {
            continue;
        }
        let is_hidden = name.starts_with('.');
        if is_hidden && !show_hidden {
            continue;
        }
        let path = entry.path();
        let Ok(sym_meta) = fs::symlink_metadata(&path) else {
            continue;
        };
        let is_symlink = sym_meta.file_type().is_symlink();
        let meta = if is_symlink {
            fs::metadata(&path).unwrap_or(sym_meta)
        } else {
            sym_meta
        };
        let is_dir = meta.is_dir();
        let is_exec = !is_dir && (meta.permissions().mode() & 0o111) != 0;
        let is_desktop_entry = !is_dir && name.to_ascii_lowercase().ends_with(".desktop");
        let size = if is_dir { 0 } else { meta.len() };
        let mtime = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0);

        let (mime_type, def_icon, def_glyph, is_image) = infer_mime_and_icon(&name, is_dir, is_exec);
        let mut display_name = name.clone();
        let mut icon_name = def_icon.to_string();

        if is_desktop_entry {
            if let Ok(raw) = fs::read_to_string(&path) {
                let parsed = parse_desktop_entry_str(&raw);
                if !parsed.name.is_empty() {
                    display_name = parsed.name;
                }
                if !parsed.icon.is_empty() {
                    icon_name = parsed.icon;
                }
            }
        }

        let thumb_path = if is_image && size > 0 && size <= MAX_THUMB_BYTES {
            path.to_string_lossy().to_string()
        } else {
            String::new()
        };

        items.push(DesktopEntryItem {
            name,
            display_name,
            path: path.to_string_lossy().to_string(),
            is_dir,
            is_symlink,
            is_desktop_entry,
            is_hidden,
            is_image,
            size,
            mtime,
            mime_type: mime_type.to_string(),
            icon_name,
            icon_glyph: def_glyph.to_string(),
            thumb_path,
        });
    }

    items.sort_by(|a, b| {
        b.is_dir
            .cmp(&a.is_dir)
            .then_with(|| a.display_name.to_lowercase().cmp(&b.display_name.to_lowercase()))
    });
    Ok(items)
}

pub fn stat_entry(dir: &Path, name: &str) -> Result<DesktopStatInfo, String> {
    let path = safe_desktop_child(dir, name)?;
    let sym_meta = fs::symlink_metadata(&path).map_err(|e| format!("stat failed: {e}"))?;
    let is_symlink = sym_meta.file_type().is_symlink();
    let link_target = if is_symlink {
        fs::read_link(&path)
            .map(|p| p.to_string_lossy().to_string())
            .unwrap_or_default()
    } else {
        String::new()
    };
    let meta = if is_symlink {
        fs::metadata(&path).unwrap_or(sym_meta)
    } else {
        sym_meta
    };
    let is_dir = meta.is_dir();
    let mode = meta.permissions().mode();
    let is_exec = !is_dir && (mode & 0o111) != 0;
    let is_desktop_entry = !is_dir && name.to_ascii_lowercase().ends_with(".desktop");
    let (mime_type, def_icon, def_glyph, _) = infer_mime_and_icon(name, is_dir, is_exec);

    let mut display_name = name.to_string();
    let mut icon_name = def_icon.to_string();
    if is_desktop_entry {
        if let Ok(raw) = fs::read_to_string(&path) {
            let parsed = parse_desktop_entry_str(&raw);
            if !parsed.name.is_empty() {
                display_name = parsed.name;
            }
            if !parsed.icon.is_empty() {
                icon_name = parsed.icon;
            }
        }
    }

    let item_count = if is_dir {
        fs::read_dir(&path).map(|rd| rd.count()).unwrap_or(0)
    } else {
        0
    };
    let mtime = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);

    Ok(DesktopStatInfo {
        ok: true,
        name: name.to_string(),
        display_name,
        path: path.to_string_lossy().to_string(),
        is_dir,
        is_symlink,
        link_target,
        size: if is_dir { 0 } else { meta.len() },
        item_count,
        mode_octal: format!("{:04o}", mode & 0o7777),
        mode_symbolic: format_mode_symbolic(mode, is_dir, is_symlink),
        mtime,
        mime_type: mime_type.to_string(),
        icon_name,
        icon_glyph: def_glyph.to_string(),
    })
}

// ============================================================================
// Create, Rename, Copy/Cut/Paste, Open
// ============================================================================

pub fn create_folder(dir: &Path, desired: &str) -> Result<(String, PathBuf), String> {
    fs::create_dir_all(dir).map_err(|e| format!("mkdir desktop: {e}"))?;
    let name = unique_entry_name(dir, desired, true)?;
    let path = safe_desktop_child(dir, &name)?;
    fs::create_dir(&path).map_err(|e| format!("create_dir failed: {e}"))?;
    Ok((name, path))
}

pub fn create_file(dir: &Path, desired: &str, template: &str) -> Result<(String, PathBuf), String> {
    fs::create_dir_all(dir).map_err(|e| format!("mkdir desktop: {e}"))?;
    let tpl = template.trim().to_ascii_lowercase();
    let adjusted = match tpl.as_str() {
        "sh" if !desired.to_ascii_lowercase().ends_with(".sh") => format!("{desired}.sh"),
        "desktop" if !desired.to_ascii_lowercase().ends_with(".desktop") => format!("{desired}.desktop"),
        "txt" if !desired.contains('.') => format!("{desired}.txt"),
        _ => desired.to_string(),
    };
    let name = unique_entry_name(dir, &adjusted, false)?;
    let path = safe_desktop_child(dir, &name)?;

    let body = match tpl.as_str() {
        "sh" => "#!/usr/bin/env bash\nset -euo pipefail\n\n".to_string(),
        "desktop" => {
            let stem = name.strip_suffix(".desktop").unwrap_or(&name);
            format!(
                "[Desktop Entry]\nType=Application\nName={stem}\nExec=\nIcon=application-x-executable\nTerminal=false\n"
            )
        }
        _ => String::new(),
    };

    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)
        .map_err(|e| format!("create file failed: {e}"))?;
    if !body.is_empty() {
        f.write_all(body.as_bytes())
            .map_err(|e| format!("write template failed: {e}"))?;
    }
    if tpl == "sh" {
        let _ = fs::set_permissions(&path, fs::Permissions::from_mode(0o755));
    }
    Ok((name, path))
}

pub fn rename_entry(dir: &Path, old_name: &str, new_name: &str) -> Result<(String, PathBuf), String> {
    let old_path = safe_desktop_child(dir, old_name)?;
    let clean_new = validate_entry_name(new_name)?;
    let new_path = safe_desktop_child(dir, &clean_new)?;

    if fs::symlink_metadata(&old_path).is_err() {
        return Err(format!("not found: '{old_name}'"));
    }
    if old_path == new_path {
        return Ok((clean_new, new_path));
    }
    if fs::symlink_metadata(&new_path).is_ok() {
        return Err(format!("already exists: '{clean_new}'"));
    }
    fs::rename(&old_path, &new_path).map_err(|e| format!("rename failed: {e}"))?;
    Ok((clean_new, new_path))
}

fn percent_encode_path(path: &Path) -> String {
    let mut out = String::new();
    for &b in path.as_os_str().as_bytes() {
        let safe = b.is_ascii_alphanumeric() || matches!(b, b'/' | b'-' | b'_' | b'.' | b'~');
        if safe {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn percent_decode_uri_path(raw: &str) -> Option<PathBuf> {
    let stripped = raw.trim().strip_prefix("file://")?;
    // Ignore host component if present (file://localhost/...)
    let path_part = if let Some(rest) = stripped.strip_prefix("localhost/") {
        format!("/{rest}")
    } else if stripped.starts_with('/') {
        stripped.to_string()
    } else {
        return None;
    };
    let bytes = path_part.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(v) = u8::from_str_radix(hex, 16) {
                    out.push(v);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    use std::ffi::OsString;
    use std::os::unix::ffi::OsStringExt;
    Some(PathBuf::from(OsString::from_vec(out)))
}

fn write_wayland_uri_clipboard(paths: &[PathBuf], cut: bool) -> Result<(), String> {
    let uris: Vec<String> = paths
        .iter()
        .map(|p| format!("file://{}", percent_encode_path(p)))
        .collect();
    let uri_list = format!("{}\r\n", uris.join("\r\n"));

    let meta = ClipboardMeta {
        mode: if cut { "cut".to_string() } else { "copy".to_string() },
        paths: paths.iter().map(|p| p.to_string_lossy().to_string()).collect(),
    };
    if let Ok(raw) = serde_json::to_string(&meta) {
        let _ = fs::write(runtime_clip_meta_path(), raw);
    }

    if let Ok(mut child) = Command::new("wl-copy")
        .args(["--type", "text/uri-list"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(uri_list.as_bytes());
        }
        let _ = child.wait();
    }
    Ok(())
}

fn read_clipboard_sources() -> (bool, Vec<PathBuf>) {
    let meta: Option<ClipboardMeta> = fs::read_to_string(runtime_clip_meta_path())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok());

    // Try Wayland text/uri-list first (interop with Dolphin / Thunar / Nautilus)
    if let Ok(out) = Command::new("wl-paste")
        .args(["--no-newline", "--type", "text/uri-list"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    {
        if out.status.success() {
            let text = String::from_utf8_lossy(&out.stdout);
            let mut paths = Vec::new();
            for line in text.lines() {
                let t = line.trim();
                if t.is_empty() || t.starts_with('#') {
                    continue;
                }
                if let Some(p) = percent_decode_uri_path(t) {
                    if fs::symlink_metadata(&p).is_ok() {
                        paths.push(p);
                    }
                }
            }
            if !paths.is_empty() {
                let is_cut = meta.as_ref().is_some_and(|m| {
                    m.mode == "cut"
                        && m.paths.len() == paths.len()
                        && paths
                            .iter()
                            .all(|p| m.paths.contains(&p.to_string_lossy().to_string()))
                });
                return (is_cut, paths);
            }
        }
    }

    // Fallback to x-special/gnome-copied-files (Thunar / GTK apps)
    if let Ok(out) = Command::new("wl-paste")
        .args(["--no-newline", "--type", "x-special/gnome-copied-files"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    {
        if out.status.success() {
            let text = String::from_utf8_lossy(&out.stdout);
            let mut lines = text.lines();
            if let Some(first) = lines.next() {
                let is_cut = first.trim().eq_ignore_ascii_case("cut");
                let mut paths = Vec::new();
                for line in lines {
                    if let Some(p) = percent_decode_uri_path(line) {
                        if fs::symlink_metadata(&p).is_ok() {
                            paths.push(p);
                        }
                    }
                }
                if !paths.is_empty() {
                    return (is_cut, paths);
                }
            }
        }
    }

    // Fallback to our runtime clipboard cache
    if let Some(m) = meta {
        let paths: Vec<PathBuf> = m
            .paths
            .into_iter()
            .map(PathBuf::from)
            .filter(|p| fs::symlink_metadata(p).is_ok())
            .collect();
        return (m.mode == "cut", paths);
    }

    (false, Vec::new())
}

fn copy_recursive(src: &Path, dst: &Path) -> io::Result<()> {
    let meta = fs::symlink_metadata(src)?;
    if meta.file_type().is_symlink() {
        let target = fs::read_link(src)?;
        std::os::unix::fs::symlink(target, dst)?;
        return Ok(());
    }
    if meta.is_dir() {
        fs::create_dir_all(dst)?;
        for entry in fs::read_dir(src)? {
            let entry = entry?;
            copy_recursive(&entry.path(), &dst.join(entry.file_name()))?;
        }
        return Ok(());
    }
    fs::copy(src, dst)?;
    Ok(())
}

pub fn paste_into_desktop(dir: &Path) -> Result<Vec<String>, String> {
    fs::create_dir_all(dir).map_err(|e| format!("mkdir desktop: {e}"))?;
    let (is_cut, sources) = read_clipboard_sources();
    if sources.is_empty() {
        return Err("clipboard has no files to paste".to_string());
    }

    let mut created = Vec::new();
    for src in &sources {
        let Some(base_os) = src.file_name() else {
            continue;
        };
        let base_name = base_os.to_string_lossy().to_string();
        let is_dir = fs::symlink_metadata(src)
            .map(|m| m.is_dir())
            .unwrap_or(false);

        // If cutting a file already inside desktop dir to the same spot, skip no-op
        if is_cut && src.parent() == Some(dir) {
            continue;
        }

        let target_name = unique_entry_name(dir, &base_name, is_dir)?;
        let dst = safe_desktop_child(dir, &target_name)?;

        if is_cut {
            if fs::rename(src, &dst).is_err() {
                copy_recursive(src, &dst).map_err(|e| format!("move copy failed: {e}"))?;
                if is_dir {
                    let _ = fs::remove_dir_all(src);
                } else {
                    let _ = fs::remove_file(src);
                }
            }
        } else {
            copy_recursive(src, &dst).map_err(|e| format!("copy failed: {e}"))?;
        }
        created.push(target_name);
    }

    if is_cut {
        let _ = fs::remove_file(runtime_clip_meta_path());
    }
    Ok(created)
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MoveIntoFolderResult {
    pub ok: bool,
    pub moved_count: usize,
    pub target_folder: String,
    pub mode: String,
    pub moved_names: Vec<String>,
    pub dest_names: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub skipped: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub errors: Vec<String>,
}

/// Moves or copies direct children of `desk_dir` into `desk_dir/<target_folder>`.
/// Validates all paths strictly inside `desk_dir`, prevents self-nesting, and
/// avoids overwrites by allocating `name (1).ext`, `name (2).ext`.
pub fn move_into_folder(
    desk_dir: &Path,
    names: &[String],
    target_folder: &str,
    mode: &str,
) -> Result<MoveIntoFolderResult, String> {
    let op_mode = match mode.trim().to_ascii_lowercase().as_str() {
        "move" => "move",
        "copy" => "copy",
        other => return Err(format!("invalid mode '{other}' (expected move|copy)")),
    };

    let clean_target = validate_entry_name(target_folder)?;
    let target_path = safe_desktop_child(desk_dir, &clean_target)?;

    // Reject missing targets, non-directories, and broken symlinks
    let target_meta = fs::metadata(&target_path)
        .map_err(|_| format!("target folder not found or broken symlink: '{clean_target}'"))?;
    if !target_meta.is_dir() {
        return Err(format!("target is not a directory: '{clean_target}'"));
    }
    let target_canon = fs::canonicalize(&target_path)
        .map_err(|e| format!("cannot resolve target folder: {e}"))?;

    let mut moved_names = Vec::new();
    let mut dest_names = Vec::new();
    let mut skipped = Vec::new();
    let mut errors = Vec::new();

    for raw in names {
        let clean_name = match validate_entry_name(raw) {
            Ok(n) => n,
            Err(e) => {
                errors.push(format!("{raw}: {e}"));
                continue;
            }
        };
        if clean_name == clean_target {
            skipped.push(clean_name);
            continue;
        }
        let src_path = match safe_desktop_child(desk_dir, &clean_name) {
            Ok(p) => p,
            Err(e) => {
                errors.push(format!("{clean_name}: {e}"));
                continue;
            }
        };
        let sym_meta = match fs::symlink_metadata(&src_path) {
            Ok(m) => m,
            Err(e) => {
                errors.push(format!("{clean_name}: {e}"));
                continue;
            }
        };
        let is_symlink = sym_meta.file_type().is_symlink();
        let is_dir = !is_symlink && sym_meta.is_dir();

        // Guard against moving/copying a directory into itself or a symlink pointing inside it
        if is_dir {
            if let Ok(src_canon) = fs::canonicalize(&src_path) {
                if target_canon == src_canon || target_canon.starts_with(&src_canon) {
                    skipped.push(clean_name);
                    continue;
                }
            }
        }

        let unique_dst_name = match unique_entry_name_from(&target_path, &clean_name, is_dir, 1) {
            Ok(u) => u,
            Err(e) => {
                errors.push(format!("{clean_name}: {e}"));
                continue;
            }
        };
        let dst_path = target_path.join(&unique_dst_name);
        if dst_path.parent() != Some(target_path.as_path()) {
            errors.push(format!("{clean_name}: destination escapes target folder"));
            continue;
        }

        let op_res = if op_mode == "copy" {
            copy_recursive(&src_path, &dst_path).map_err(|e| format!("copy failed: {e}"))
        } else if fs::rename(&src_path, &dst_path).is_ok() {
            Ok(())
        } else {
            // Cross-device EXDEV fallback: copy recursively, then remove source
            copy_recursive(&src_path, &dst_path)
                .map_err(|e| format!("move copy failed: {e}"))
                .and_then(|()| {
                    if is_dir {
                        fs::remove_dir_all(&src_path).map_err(|e| format!("cleanup dir failed: {e}"))
                    } else {
                        fs::remove_file(&src_path).map_err(|e| format!("cleanup file failed: {e}"))
                    }
                })
        };

        match op_res {
            Ok(()) => {
                moved_names.push(clean_name);
                dest_names.push(unique_dst_name);
            }
            Err(e) => errors.push(format!("{clean_name}: {e}")),
        }
    }

    Ok(MoveIntoFolderResult {
        ok: !moved_names.is_empty() || errors.is_empty(),
        moved_count: moved_names.len(),
        target_folder: clean_target,
        mode: op_mode.to_string(),
        moved_names,
        dest_names,
        skipped,
        errors,
    })
}

// ============================================================================
// Drag-and-Drop Imports: add_app_shortcut & import_uris (copy / move / link)
// ============================================================================

fn app_search_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    let home = home_dir();
    dirs.push(xdg_data_home().join("applications"));
    if let Ok(xdg_dirs) = env::var("XDG_DATA_DIRS") {
        for part in xdg_dirs.split(':') {
            let t = part.trim();
            if !t.is_empty() {
                let p = PathBuf::from(t).join("applications");
                if !dirs.contains(&p) {
                    dirs.push(p);
                }
            }
        }
    }
    for extra in [
        PathBuf::from("/usr/local/share/applications"),
        PathBuf::from("/usr/share/applications"),
        home.join(".local/share/flatpak/exports/share/applications"),
        PathBuf::from("/var/lib/flatpak/exports/share/applications"),
        PathBuf::from("/var/lib/snapd/desktop/applications"),
    ] {
        if !dirs.contains(&extra) {
            dirs.push(extra);
        }
    }
    dirs
}

fn resolve_desktop_source_file(input: &str) -> Result<PathBuf, String> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return Err("empty app id or desktop file path".to_string());
    }
    // Accept file:// URI directly if dragged as URI
    let candidate_str = if trimmed.starts_with("file://") {
        percent_decode_uri_path(trimmed)
            .map(|p| p.to_string_lossy().to_string())
            .ok_or_else(|| "invalid file URI".to_string())?
    } else {
        trimmed.to_string()
    };

    let cand_path = PathBuf::from(&candidate_str);
    if cand_path.is_absolute() {
        if candidate_str.contains("/../") || candidate_str.ends_with("/..") {
            return Err("path traversal not allowed".to_string());
        }
        if cand_path.is_file()
            && cand_path
                .extension()
                .and_then(|e| e.to_str())
                .is_some_and(|e| e.eq_ignore_ascii_case("desktop"))
        {
            return Ok(cand_path);
        }
        return Err(format!("desktop entry not found: {}", cand_path.display()));
    }

    // Lookup by desktop app id across XDG + Flatpak application directories
    let clean_id = validate_entry_name(&candidate_str)?;
    let filename = if clean_id.to_ascii_lowercase().ends_with(".desktop") {
        clean_id
    } else {
        format!("{clean_id}.desktop")
    };
    let lower_target = filename.to_ascii_lowercase();

    for dir in app_search_dirs() {
        let exact = dir.join(&filename);
        if exact.is_file() {
            return Ok(exact);
        }
        if let Ok(rd) = fs::read_dir(&dir) {
            for ent in rd.flatten() {
                let p = ent.path();
                if p.is_file()
                    && ent
                        .file_name()
                        .to_string_lossy()
                        .to_ascii_lowercase()
                        == lower_target
                {
                    return Ok(p);
                }
            }
        }
    }

    Err(format!("application shortcut not found for '{trimmed}'"))
}

pub fn add_app_shortcut(
    desk_dir: &Path,
    desktop_path_or_id: &str,
) -> Result<(String, String, PathBuf), String> {
    let src = resolve_desktop_source_file(desktop_path_or_id)?;
    let base_name = src
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or_else(|| "invalid desktop filename".to_string())?;

    fs::create_dir_all(desk_dir).map_err(|e| format!("mkdir desktop: {e}"))?;
    let target_name = unique_entry_name(desk_dir, base_name, false)?;
    let dst = safe_desktop_child(desk_dir, &target_name)?;

    fs::copy(&src, &dst).map_err(|e| format!("copy shortcut failed: {e}"))?;
    fs::set_permissions(&dst, fs::Permissions::from_mode(0o755))
        .map_err(|e| format!("chmod +x shortcut failed: {e}"))?;

    let display_name = fs::read_to_string(&dst)
        .ok()
        .map(|raw| parse_desktop_entry_str(&raw).name)
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| target_name.clone());

    Ok((target_name, display_name, dst))
}

fn decode_drop_uri_or_path(raw: &str) -> Result<PathBuf, String> {
    let t = raw.trim();
    if t.is_empty() {
        return Err("empty URI".to_string());
    }
    if t.starts_with("file://") {
        percent_decode_uri_path(t).ok_or_else(|| format!("invalid file URI: '{t}'"))
    } else if t.starts_with('/') {
        Ok(PathBuf::from(t))
    } else {
        Err(format!("unsupported URI scheme: '{t}'"))
    }
}

pub fn import_uris(
    desk_dir: &Path,
    raw_uris: &[String],
    mode: &str,
    target_subdir: Option<&str>,
) -> Result<Vec<String>, String> {
    let op_mode = match mode.trim().to_ascii_lowercase().as_str() {
        "copy" => "copy",
        "move" => "move",
        "link" => "link",
        other => return Err(format!("invalid import mode '{other}' (expected copy|move|link)")),
    };

    fs::create_dir_all(desk_dir).map_err(|e| format!("mkdir desktop: {e}"))?;
    let dst_dir = if let Some(sub) = target_subdir.map(str::trim).filter(|s| !s.is_empty()) {
        let p = safe_desktop_child(desk_dir, sub)?;
        if !p.is_dir() {
            return Err(format!("target subfolder is not a directory: '{sub}'"));
        }
        p
    } else {
        desk_dir.to_path_buf()
    };

    let dst_canon = fs::canonicalize(&dst_dir).unwrap_or_else(|_| dst_dir.clone());
    let mut created = Vec::new();

    for raw in raw_uris {
        let src = decode_drop_uri_or_path(raw)?;
        let meta = fs::symlink_metadata(&src)
            .map_err(|e| format!("source not accessible '{}': {e}", src.display()))?;
        let is_symlink = meta.file_type().is_symlink();
        let is_dir = !is_symlink && meta.is_dir();

        // Guard against copying/moving a directory into itself or a descendant
        if is_dir && op_mode != "link" {
            if let Ok(src_canon) = fs::canonicalize(&src) {
                if dst_canon == src_canon || dst_canon.starts_with(&src_canon) {
                    return Err(format!(
                        "cannot {op_mode} directory '{}' into itself",
                        src.display()
                    ));
                }
            }
        }

        let base_name = src
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or_else(|| format!("invalid source filename: '{}'", src.display()))?;

        // No-op when moving an item onto its own current parent directory
        if op_mode == "move" {
            if let Some(sp) = src.parent() {
                let sp_canon = fs::canonicalize(sp).unwrap_or_else(|_| sp.to_path_buf());
                if sp_canon == dst_canon {
                    continue;
                }
            }
        }

        let target_name = unique_entry_name(&dst_dir, base_name, is_dir)?;
        let dst = safe_desktop_child(&dst_dir, &target_name)?;

        match op_mode {
            "copy" => {
                copy_recursive(&src, &dst).map_err(|e| format!("copy failed: {e}"))?;
            }
            "move" => {
                if fs::rename(&src, &dst).is_err() {
                    copy_recursive(&src, &dst).map_err(|e| format!("move copy failed: {e}"))?;
                    if is_dir {
                        let _ = fs::remove_dir_all(&src);
                    } else {
                        let _ = fs::remove_file(&src);
                    }
                }
            }
            "link" => {
                std::os::unix::fs::symlink(&src, &dst)
                    .map_err(|e| format!("symlink failed: {e}"))?;
            }
            _ => unreachable!(),
        }
        created.push(target_name);
    }

    Ok(created)
}

// ============================================================================
// Safe Freedesktop Trash & Confirmed Permanent Delete
// ============================================================================

fn format_utc_trash_date() -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as libc::time_t)
        .unwrap_or(0);
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe {
        libc::localtime_r(&now, &mut tm);
    }
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}",
        tm.tm_year + 1900,
        tm.tm_mon + 1,
        tm.tm_mday,
        tm.tm_hour,
        tm.tm_min,
        tm.tm_sec
    )
}

/// Moves `src` into `trash_root/{files,info}` strictly per Freedesktop Trash spec 1.0.
pub fn move_to_freedesktop_trash(src: &Path, trash_root: &Path) -> Result<String, String> {
    if fs::symlink_metadata(src).is_err() {
        return Err(format!("not found: {}", src.display()));
    }
    let files_dir = trash_root.join("files");
    let info_dir = trash_root.join("info");
    fs::create_dir_all(&files_dir).map_err(|e| format!("mkdir Trash/files: {e}"))?;
    fs::create_dir_all(&info_dir).map_err(|e| format!("mkdir Trash/info: {e}"))?;

    let orig_name = src
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or_else(|| "invalid source filename".to_string())?;

    let mut trash_name = orig_name.to_string();
    let mut info_file = info_dir.join(format!("{trash_name}.trashinfo"));
    let mut dest_file = files_dir.join(&trash_name);

    // Atomically reserve unique .trashinfo via create_new (O_EXCL)
    let mut counter = 2u32;
    let mut handle: File = loop {
        match OpenOptions::new().write(true).create_new(true).open(&info_file) {
            Ok(f) => break f,
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists && counter < 10000 => {
                trash_name = format!("{orig_name}.{counter}");
                info_file = info_dir.join(format!("{trash_name}.trashinfo"));
                dest_file = files_dir.join(&trash_name);
                counter += 1;
            }
            Err(e) => return Err(format!("create trashinfo failed: {e}")),
        }
    };

    let trashinfo_body = format!(
        "[Trash Info]\nPath={}\nDeletionDate={}\n",
        percent_encode_path(src),
        format_utc_trash_date()
    );
    if let Err(e) = handle.write_all(trashinfo_body.as_bytes()) {
        let _ = fs::remove_file(&info_file);
        return Err(format!("write trashinfo failed: {e}"));
    }
    drop(handle);

    if let Err(e) = fs::rename(src, &dest_file) {
        let _ = fs::remove_file(&info_file);
        // Cross-device fallback to gio / kioclient / trash-put
        if e.raw_os_error() == Some(libc::EXDEV) {
            for (bin, args) in [
                ("gio", vec!["trash".to_string(), src.to_string_lossy().to_string()]),
                (
                    "kioclient",
                    vec![
                        "move".to_string(),
                        src.to_string_lossy().to_string(),
                        "trash:/".to_string(),
                    ],
                ),
                ("trash-put", vec![src.to_string_lossy().to_string()]),
            ] {
                if let Ok(st) = Command::new(bin)
                    .args(&args)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status()
                {
                    if st.success() {
                        return Ok(trash_name);
                    }
                }
            }
        }
        return Err(format!("move to trash failed: {e}"));
    }

    Ok(trash_name)
}

pub fn trash_entries(dir: &Path, names: &[String], trash_root: &Path) -> Result<Vec<String>, String> {
    let mut trashed = Vec::new();
    for raw in names {
        let path = safe_desktop_child(dir, raw)?;
        let tn = move_to_freedesktop_trash(&path, trash_root)?;
        trashed.push(tn);
    }
    Ok(trashed)
}

pub fn delete_permanent_entries(dir: &Path, names: &[String]) -> Result<Vec<String>, String> {
    let mut deleted = Vec::new();
    for raw in names {
        let path = safe_desktop_child(dir, raw)?;
        let meta = fs::symlink_metadata(&path).map_err(|e| format!("stat '{raw}': {e}"))?;
        if meta.file_type().is_symlink() || !meta.is_dir() {
            fs::remove_file(&path).map_err(|e| format!("remove '{raw}': {e}"))?;
        } else {
            fs::remove_dir_all(&path).map_err(|e| format!("remove dir '{raw}': {e}"))?;
        }
        deleted.push(raw.clone());
    }
    Ok(deleted)
}

fn spawn_detached(cmd: &mut Command) -> Result<(), String> {
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    cmd.spawn().map(|_| ()).map_err(|e| format!("spawn failed: {e}"))
}

fn open_entry(dir: &Path, name: &str) -> Result<(), String> {
    let path = safe_desktop_child(dir, name)?;
    if fs::symlink_metadata(&path).is_err() {
        return Err(format!("not found: '{name}'"));
    }
    if name.to_ascii_lowercase().ends_with(".desktop") && path.is_file() {
        if let Ok(raw) = fs::read_to_string(&path) {
            let parsed = parse_desktop_entry_str(&raw);
            if !parsed.exec.is_empty() {
                let mut cmd = Command::new("sh");
                cmd.args(["-c", &parsed.exec]).current_dir(dir);
                return spawn_detached(&mut cmd);
            }
        }
        // Fallback to gio launch
        let mut cmd = Command::new("gio");
        cmd.arg("launch").arg(&path);
        if spawn_detached(&mut cmd).is_ok() {
            return Ok(());
        }
    }
    let mut cmd = Command::new("xdg-open");
    cmd.arg(&path);
    spawn_detached(&mut cmd)
}

fn open_terminal(target_dir: &Path) -> Result<(), String> {
    let mut candidates: Vec<String> = Vec::new();
    if let Ok(t) = env::var("TERMINAL") {
        if !t.trim().is_empty() {
            candidates.push(t.trim().to_string());
        }
    }
    for bin in [
        "kitty",
        "foot",
        "alacritty",
        "ghostty",
        "wezterm",
        "konsole",
        "gnome-terminal",
        "xfce4-terminal",
    ] {
        if !candidates.iter().any(|c| c == bin) {
            candidates.push(bin.to_string());
        }
    }
    for term in candidates {
        let mut cmd = Command::new(&term);
        cmd.current_dir(target_dir);
        if spawn_detached(&mut cmd).is_ok() {
            return Ok(());
        }
    }
    Err("no terminal emulator found".to_string())
}

// ============================================================================
// Zero-idle-CPU Linux inotify directory watcher
// ============================================================================

fn run_inotify_watch(dir: &Path) -> i32 {
    // Ensure watcher terminates immediately if parent (`quickshell`) exits or restarts
    unsafe {
        libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
    }
    let _ = fs::create_dir_all(dir);
    let fd = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
    if fd < 0 {
        eprintln!("qsua desktop watch: inotify_init1 failed");
        return 1;
    }

    let Ok(cpath) = CString::new(dir.as_os_str().as_bytes()) else {
        unsafe { libc::close(fd) };
        return 1;
    };

    let mask = libc::IN_CREATE
        | libc::IN_DELETE
        | libc::IN_MOVED_FROM
        | libc::IN_MOVED_TO
        | libc::IN_CLOSE_WRITE
        | libc::IN_ATTRIB
        | libc::IN_DELETE_SELF
        | libc::IN_MOVE_SELF;
    let wd = unsafe { libc::inotify_add_watch(fd, cpath.as_ptr(), mask) };
    if wd < 0 {
        unsafe { libc::close(fd) };
        eprintln!("qsua desktop watch: inotify_add_watch failed for {}", dir.display());
        return 1;
    }

    let stdout = io::stdout();
    let mut out = stdout.lock();
    let ready = json!({ "event": "ready", "dir": dir.to_string_lossy() });
    if writeln!(out, "{ready}").is_err() || out.flush().is_err() {
        unsafe { libc::close(fd) };
        return 0;
    }

    let mut buf = [0u8; 4096];
    let mut pfd = libc::pollfd {
        fd,
        events: libc::POLLIN,
        revents: 0,
    };

    loop {
        let rc = unsafe { libc::poll(&mut pfd, 1, -1) };
        if rc < 0 {
            let err = io::Error::last_os_error();
            if err.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
        if (pfd.revents & (libc::POLLERR | libc::POLLHUP | libc::POLLNVAL)) != 0 {
            break;
        }

        // Drain initial burst and coalesce rapid writes (e.g. copy/download) for 80ms
        let mut saw_any = false;
        loop {
            let n = unsafe { libc::read(fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
            if n > 0 {
                saw_any = true;
            } else {
                break;
            }
        }
        if saw_any {
            loop {
                let drc = unsafe { libc::poll(&mut pfd, 1, 80) };
                if drc <= 0 {
                    break;
                }
                loop {
                    let n = unsafe { libc::read(fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
                    if n <= 0 {
                        break;
                    }
                }
            }
            let ev = json!({ "event": "changed", "dir": dir.to_string_lossy() });
            if writeln!(out, "{ev}").is_err() || out.flush().is_err() {
                break;
            }
        }
    }

    unsafe { libc::close(fd) };
    0
}

// ============================================================================
// CLI Entrypoint (`qsua desktop ...`)
// ============================================================================

fn emit_err(msg: &str, code: i32) -> i32 {
    println!("{}", json!({ "ok": false, "error": msg }));
    code
}

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage: qsua desktop <info|list|watch|create-folder|create-file|rename|copy|cut|paste|trash|delete-permanent|open|open-terminal|open-fm|stat> [flags]");
        return 2;
    }

    let sub = args[0].as_str();
    let rest = &args[1..];

    let mut dir_override: Option<String> = None;
    let mut show_hidden = false;
    let mut template = "txt".to_string();
    let mut mode = "copy".to_string();
    let mut mode_explicit = false;
    let mut subdir: Option<String> = None;
    let mut target_folder: Option<String> = None;
    let mut confirm = false;
    let mut positional: Vec<String> = Vec::new();

    let mut i = 0;
    while i < rest.len() {
        match rest[i].as_str() {
            "--dir" => {
                i += 1;
                if i < rest.len() {
                    dir_override = Some(rest[i].clone());
                }
            }
            "--show-hidden" => show_hidden = true,
            "--template" => {
                i += 1;
                if i < rest.len() {
                    template = rest[i].clone();
                }
            }
            "--mode" => {
                i += 1;
                if i < rest.len() {
                    mode = rest[i].clone();
                    mode_explicit = true;
                }
            }
            "--subdir" => {
                i += 1;
                if i < rest.len() {
                    subdir = Some(rest[i].clone());
                }
            }
            "--target" => {
                i += 1;
                if i < rest.len() {
                    target_folder = Some(rest[i].clone());
                }
            }
            "--confirm" => confirm = true,
            s => positional.push(s.to_string()),
        }
        i += 1;
    }

    let desk_dir = resolve_desktop_dir(dir_override.as_deref());

    match sub {
        "info" => {
            println!("{}", json!({ "ok": true, "dir": desk_dir.to_string_lossy() }));
            0
        }
        "watch" => run_inotify_watch(&desk_dir),
        "list" => match list_desktop(&desk_dir, show_hidden) {
            Ok(items) => {
                println!(
                    "{}",
                    json!({
                        "ok": true,
                        "dir": desk_dir.to_string_lossy(),
                        "count": items.len(),
                        "items": items
                    })
                );
                0
            }
            Err(e) => emit_err(&e, 1),
        },
        "create-folder" => {
            let desired = positional.first().map(|s| s.as_str()).unwrap_or("New Folder");
            match create_folder(&desk_dir, desired) {
                Ok((name, path)) => {
                    println!("{}", json!({ "ok": true, "name": name, "path": path.to_string_lossy() }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "create-file" => {
            let desired = positional.first().map(|s| s.as_str()).unwrap_or("New File");
            match create_file(&desk_dir, desired, &template) {
                Ok((name, path)) => {
                    println!("{}", json!({ "ok": true, "name": name, "path": path.to_string_lossy() }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "rename" => {
            if positional.len() < 2 {
                return emit_err("usage: qsua desktop rename <old> <new>", 2);
            }
            match rename_entry(&desk_dir, &positional[0], &positional[1]) {
                Ok((name, path)) => {
                    println!("{}", json!({ "ok": true, "name": name, "path": path.to_string_lossy() }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "copy" | "cut" => {
            if positional.is_empty() {
                return emit_err("missing filenames", 2);
            }
            let mut paths = Vec::new();
            for n in &positional {
                match safe_desktop_child(&desk_dir, n) {
                    Ok(p) if fs::symlink_metadata(&p).is_ok() => paths.push(p),
                    Ok(_) => return emit_err(&format!("not found: '{n}'"), 1),
                    Err(e) => return emit_err(&e, 1),
                }
            }
            let cut = sub == "cut";
            match write_wayland_uri_clipboard(&paths, cut) {
                Ok(()) => {
                    println!("{}", json!({ "ok": true, "mode": sub, "count": paths.len() }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "paste" => match paste_into_desktop(&desk_dir) {
            Ok(created) => {
                println!("{}", json!({ "ok": true, "created": created }));
                0
            }
            Err(e) => emit_err(&e, 1),
        },
        "add-app-shortcut" => {
            let Some(app_ref) = positional.first() else {
                return emit_err("usage: qsua desktop add-app-shortcut <desktop_path_or_id>", 2);
            };
            match add_app_shortcut(&desk_dir, app_ref) {
                Ok((name, display_name, path)) => {
                    println!(
                        "{}",
                        json!({
                            "ok": true,
                            "name": name,
                            "displayName": display_name,
                            "path": path.to_string_lossy()
                        })
                    );
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "import-uris" => {
            if positional.is_empty() {
                return emit_err("usage: qsua desktop import-uris --mode copy|move|link [--subdir <name>] <uri...>", 2);
            }
            match import_uris(&desk_dir, &positional, &mode, subdir.as_deref()) {
                Ok(created) => {
                    println!(
                        "{}",
                        json!({
                            "ok": true,
                            "mode": mode,
                            "subdir": subdir.unwrap_or_default(),
                            "created": created
                        })
                    );
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "move-into-folder" => {
            let Some(tf) = target_folder.as_deref().filter(|s| !s.trim().is_empty()) else {
                return emit_err("usage: qsua desktop move-into-folder --target <folder> [--mode move|copy] <name...>", 2);
            };
            if positional.is_empty() {
                return emit_err("missing source item names", 2);
            }
            let eff_mode = if mode_explicit { mode.as_str() } else { "move" };
            match move_into_folder(&desk_dir, &positional, tf, eff_mode) {
                Ok(res) => {
                    let ok = res.ok;
                    println!("{}", serde_json::to_string(&res).unwrap_or_default());
                    if ok { 0 } else { 1 }
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "trash" => {
            if positional.is_empty() {
                return emit_err("missing filenames", 2);
            }
            let trash_root = xdg_data_home().join("Trash");
            match trash_entries(&desk_dir, &positional, &trash_root) {
                Ok(trashed) => {
                    println!("{}", json!({ "ok": true, "trashed": trashed }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "delete-permanent" => {
            if !confirm {
                return emit_err("permanent deletion requires --confirm flag", 2);
            }
            if positional.is_empty() {
                return emit_err("missing filenames", 2);
            }
            match delete_permanent_entries(&desk_dir, &positional) {
                Ok(deleted) => {
                    println!("{}", json!({ "ok": true, "deleted": deleted }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "open" => {
            let Some(name) = positional.first() else {
                return emit_err("missing filename", 2);
            };
            match open_entry(&desk_dir, name) {
                Ok(()) => {
                    println!("{}", json!({ "ok": true }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "open-terminal" => {
            let target = if let Some(sub_name) = positional.first() {
                match safe_desktop_child(&desk_dir, sub_name) {
                    Ok(p) if p.is_dir() => p,
                    _ => desk_dir.clone(),
                }
            } else {
                desk_dir.clone()
            };
            match open_terminal(&target) {
                Ok(()) => {
                    println!("{}", json!({ "ok": true }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "open-fm" => {
            let _ = fs::create_dir_all(&desk_dir);
            let mut cmd = Command::new("xdg-open");
            cmd.arg(&desk_dir);
            match spawn_detached(&mut cmd) {
                Ok(()) => {
                    println!("{}", json!({ "ok": true }));
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        "stat" => {
            let Some(name) = positional.first() else {
                return emit_err("missing filename", 2);
            };
            match stat_entry(&desk_dir, name) {
                Ok(st) => {
                    println!("{}", serde_json::to_string(&st).unwrap_or_default());
                    0
                }
                Err(e) => emit_err(&e, 1),
            }
        }
        other => emit_err(&format!("unknown desktop subcommand '{other}'"), 2),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_temp_dir(tag: &str) -> PathBuf {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let p = env::temp_dir().join(format!("qsua-desk-test-{tag}-{}-{stamp}", std::process::id()));
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn rejects_path_traversal_and_invalid_names() {
        let base = mk_temp_dir("trav");
        for bad in ["", "   ", ".", "..", "../etc/passwd", "a/b", "a\\b", "foo\0bar", "bad\nname"] {
            assert!(safe_desktop_child(&base, bad).is_err(), "expected rejection for '{bad:?}'");
        }
        let ok = safe_desktop_child(&base, "valid-file.txt").unwrap();
        assert_eq!(ok, base.join("valid-file.txt"));
        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn unique_name_deduplication_preserves_extensions() {
        let base = mk_temp_dir("uniq");
        let (n1, p1) = create_file(&base, "Notes.txt", "txt").unwrap();
        assert_eq!(n1, "Notes.txt");
        assert!(p1.is_file());

        let (n2, p2) = create_file(&base, "Notes.txt", "txt").unwrap();
        assert_eq!(n2, "Notes (2).txt");
        assert!(p2.is_file());

        let (f1, _) = create_folder(&base, "Folder").unwrap();
        let (f2, _) = create_folder(&base, "Folder").unwrap();
        assert_eq!(f1, "Folder");
        assert_eq!(f2, "Folder (2)");

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn create_file_templates_and_chmod_exec() {
        let base = mk_temp_dir("tpl");
        let (sh_name, sh_path) = create_file(&base, "hello", "sh").unwrap();
        assert_eq!(sh_name, "hello.sh");
        let content = fs::read_to_string(&sh_path).unwrap();
        assert!(content.starts_with("#!/usr/bin/env bash"));
        let mode = fs::metadata(&sh_path).unwrap().permissions().mode();
        assert_ne!(mode & 0o111, 0, "script should be executable");

        let (d_name, d_path) = create_file(&base, "MyApp", "desktop").unwrap();
        assert_eq!(d_name, "MyApp.desktop");
        let d_content = fs::read_to_string(&d_path).unwrap();
        assert!(d_content.contains("[Desktop Entry]"));
        assert!(d_content.contains("Name=MyApp"));

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn parses_desktop_entry_name_icon_exec() {
        let sample = "\
[Desktop Entry]
Type=Application
Name=Counter-Strike 2
Exec=steam steam://rungameid/730 %U
Icon=steam_icon_730
Terminal=false

[Desktop Action settings]
Name=Ignored Action Name
Exec=ignored
";
        let parsed = parse_desktop_entry_str(sample);
        assert_eq!(parsed.name, "Counter-Strike 2");
        assert_eq!(parsed.icon, "steam_icon_730");
        assert_eq!(parsed.exec, "steam steam://rungameid/730");
        assert!(!parsed.terminal);
    }

    #[test]
    fn native_freedesktop_trash_moves_and_writes_trashinfo() {
        let base = mk_temp_dir("trash-desk");
        let trash_root = mk_temp_dir("trash-root");

        let (fname, fpath) = create_file(&base, "Report 1.txt", "txt").unwrap();
        fs::write(&fpath, b"hello").unwrap();

        let (dname, dpath) = create_folder(&base, "SubFolder").unwrap();
        fs::write(dpath.join("nested.txt"), b"ok").unwrap();

        let moved = trash_entries(&base, &[fname.clone(), dname.clone()], &trash_root).unwrap();
        assert_eq!(moved.len(), 2);
        assert!(!fpath.exists());
        assert!(!dpath.exists());

        assert!(trash_root.join("files").join(&moved[0]).is_file());
        assert!(trash_root.join("files").join(&moved[1]).join("nested.txt").is_file());

        let info_txt = fs::read_to_string(
            trash_root.join("info").join(format!("{}.trashinfo", moved[0])),
        )
        .unwrap();
        assert!(info_txt.contains("[Trash Info]"));
        assert!(info_txt.contains("Path="));
        assert!(info_txt.contains("Report%201.txt"));
        assert!(info_txt.contains("DeletionDate="));

        let _ = fs::remove_dir_all(&base);
        let _ = fs::remove_dir_all(&trash_root);
    }

    #[test]
    fn add_app_shortcut_copies_sets_exec_and_deduplicates() {
        let desk = mk_temp_dir("shortcut-desk");
        let src_dir = mk_temp_dir("shortcut-src");
        let src_file = src_dir.join("demo-app.desktop");
        fs::write(
            &src_file,
            "[Desktop Entry]\nType=Application\nName=Demo App\nExec=/bin/true\nIcon=utilities-terminal\n",
        )
        .unwrap();

        let (n1, d1, p1) = add_app_shortcut(&desk, src_file.to_str().unwrap()).unwrap();
        assert_eq!(n1, "demo-app.desktop");
        assert_eq!(d1, "Demo App");
        assert!(p1.is_file());
        let mode = fs::metadata(&p1).unwrap().permissions().mode();
        assert_ne!(mode & 0o111, 0, "shortcut must have +x permissions");

        // Second addition must auto-deduplicate instead of overwriting
        let (n2, _, p2) = add_app_shortcut(&desk, src_file.to_str().unwrap()).unwrap();
        assert_eq!(n2, "demo-app (2).desktop");
        assert!(p2.is_file());

        let _ = fs::remove_dir_all(&desk);
        let _ = fs::remove_dir_all(&src_dir);
    }

    #[test]
    fn import_uris_cyrillic_copy_move_link_and_guards() {
        let desk = mk_temp_dir("imp-desk");
        let ext = mk_temp_dir("imp-ext");
        let sub = desk.join("Папка");
        fs::create_dir_all(&sub).unwrap();

        let cyr_file = ext.join("Тестовий файл 1.txt");
        fs::write(&cyr_file, b"cyrillic-payload").unwrap();
        let encoded_uri = format!("file://{}", percent_encode_path(&cyr_file));
        assert!(encoded_uri.contains("%20"));

        // 1. Copy twice -> auto-deduplicate without overwrite
        let c1 = import_uris(&desk, std::slice::from_ref(&encoded_uri), "copy", None).unwrap();
        assert_eq!(c1, vec!["Тестовий файл 1.txt"]);
        let c2 = import_uris(&desk, std::slice::from_ref(&encoded_uri), "copy", None).unwrap();
        assert_eq!(c2, vec!["Тестовий файл 1 (2).txt"]);
        assert_eq!(fs::read_to_string(desk.join(&c1[0])).unwrap(), "cyrillic-payload");

        // 2. Link -> creates symlink pointing to original file
        let l1 = import_uris(&desk, std::slice::from_ref(&encoded_uri), "link", Some("Папка")).unwrap();
        assert_eq!(l1, vec!["Тестовий файл 1.txt"]);
        let link_path = sub.join(&l1[0]);
        assert!(fs::symlink_metadata(&link_path).unwrap().file_type().is_symlink());
        assert_eq!(fs::read_link(&link_path).unwrap(), cyr_file);

        // 3. Move -> relocates file into subdir and removes original
        let m1 = import_uris(&desk, std::slice::from_ref(&encoded_uri), "move", Some("Папка")).unwrap();
        assert_eq!(m1, vec!["Тестовий файл 1 (2).txt"]);
        assert!(!cyr_file.exists());
        assert_eq!(fs::read_to_string(sub.join(&m1[0])).unwrap(), "cyrillic-payload");

        // 4. Guards: path traversal in target_subdir & copy folder into itself
        assert!(import_uris(&desk, &[encoded_uri], "copy", Some("../escape")).is_err());
        let sub_uri = format!("file://{}", percent_encode_path(&sub));
        assert!(import_uris(&desk, &[sub_uri], "copy", Some("Папка")).is_err());

        let _ = fs::remove_dir_all(&desk);
        let _ = fs::remove_dir_all(&ext);
    }

    #[test]
    fn move_into_folder_moves_files_and_folders_safely() {
        let desk = mk_temp_dir("mif-move");
        let (_, dst_dir) = create_folder(&desk, "Projects").unwrap();
        let (_, f_path) = create_file(&desk, "spec.txt", "txt").unwrap();
        fs::write(&f_path, b"spec-body").unwrap();
        let (_, sub_dir) = create_folder(&desk, "Archive").unwrap();
        fs::write(sub_dir.join("inside.txt"), b"nested").unwrap();

        let res = move_into_folder(
            &desk,
            &["spec.txt".to_string(), "Archive".to_string()],
            "Projects",
            "move",
        )
        .unwrap();

        assert!(res.ok);
        assert_eq!(res.moved_count, 2);
        assert_eq!(res.moved_names, vec!["spec.txt", "Archive"]);
        assert!(!f_path.exists());
        assert!(!sub_dir.exists());
        assert_eq!(fs::read_to_string(dst_dir.join("spec.txt")).unwrap(), "spec-body");
        assert_eq!(fs::read_to_string(dst_dir.join("Archive/inside.txt")).unwrap(), "nested");

        let _ = fs::remove_dir_all(&desk);
    }

    #[test]
    fn move_into_folder_copy_mode_and_collision_suffix() {
        let desk = mk_temp_dir("mif-copy");
        let (_, dst_dir) = create_folder(&desk, "Docs").unwrap();
        fs::write(dst_dir.join("file.txt"), b"existing-inside").unwrap();
        let (_, src_f) = create_file(&desk, "file.txt", "txt").unwrap();
        fs::write(&src_f, b"new-from-desktop").unwrap();

        let res = move_into_folder(&desk, &["file.txt".to_string()], "Docs", "copy").unwrap();
        assert!(res.ok);
        assert_eq!(res.moved_count, 1);
        assert_eq!(res.dest_names, vec!["file (1).txt"]);
        // Original stays on desktop in copy mode, existing inside target is preserved
        assert!(src_f.is_file());
        assert_eq!(fs::read_to_string(dst_dir.join("file.txt")).unwrap(), "existing-inside");
        assert_eq!(fs::read_to_string(dst_dir.join("file (1).txt")).unwrap(), "new-from-desktop");

        let _ = fs::remove_dir_all(&desk);
    }

    #[test]
    fn move_into_folder_blocks_self_nesting_and_traversal() {
        let desk = mk_temp_dir("mif-guard");
        let (_, dst_dir) = create_folder(&desk, "Target").unwrap();
        let (_, reg_file) = create_file(&desk, "plain.txt", "txt").unwrap();
        assert!(dst_dir.is_dir());
        assert!(reg_file.is_file());

        // Self-nesting is skipped safely without error or deleting folder
        let self_res = move_into_folder(&desk, &["Target".to_string()], "Target", "move").unwrap();
        assert_eq!(self_res.moved_count, 0);
        assert_eq!(self_res.skipped, vec!["Target"]);
        assert!(dst_dir.is_dir());

        // Path traversal and non-directory / missing targets are rejected
        assert!(move_into_folder(&desk, &["plain.txt".to_string()], "../escape", "move").is_err());
        assert!(move_into_folder(&desk, &["plain.txt".to_string()], "nonexistent", "move").is_err());
        assert!(move_into_folder(&desk, &["Target".to_string()], "plain.txt", "move").is_err());

        // Path traversal in source names is rejected
        let bad_src = move_into_folder(&desk, &["../etc/passwd".to_string()], "Target", "move").unwrap();
        assert_eq!(bad_src.moved_count, 0);
        assert!(!bad_src.errors.is_empty());

        let _ = fs::remove_dir_all(&desk);
    }
}
