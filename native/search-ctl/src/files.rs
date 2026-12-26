//! Fast `.gitignore`-aware file search (`search.files`), FileManager1 reveal (`search.reveal`),
//! and safe portal URI opening (`search.open`) for QuickShellUA CommandPalette.

use ignore::WalkBuilder;
use serde::Serialize;
use std::collections::HashMap;
use std::env;
use std::fs::File;
use std::os::fd::AsFd;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, UNIX_EPOCH};
use zbus::blocking::Connection;
use zbus::zvariant::{Fd, Value};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FileMatch {
    pub path: String,
    pub name: String,
    pub dir: String,
    pub ext: String,
    pub is_dir: bool,
    pub size_bytes: u64,
    pub modified_ms: u64,
    pub score: i32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FileSearchOutput {
    pub query: String,
    pub items: Vec<FileMatch>,
    pub scanned: usize,
    pub elapsed_ms: u64,
    pub truncated: bool,
}

fn default_roots() -> Vec<PathBuf> {
    let home = env::var("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("/tmp"));
    let mut roots = Vec::new();
    for rel in [
        "Documents",
        "Downloads",
        "Desktop",
        "Pictures",
        "Videos",
        "Music",
        "Projects",
        ".config/quickshell",
        ".config/hypr",
    ] {
        let p = home.join(rel);
        if p.is_dir() {
            roots.push(p);
        }
    }
    if roots.is_empty() {
        roots.push(home);
    }
    roots
}

fn fuzzy_score(needle: &str, hay: &str) -> Option<i32> {
    if needle.is_empty() {
        return None;
    }
    let n = needle.to_lowercase();
    let h = hay.to_lowercase();
    if h == n {
        return Some(1000);
    }
    if h.starts_with(&n) {
        return Some(850 - (h.len().saturating_sub(n.len()) as i32).min(120));
    }
    if let Some(pos) = h.find(&n) {
        return Some(700 - (pos as i32 * 3).min(200));
    }
    // Subsequence match
    let mut h_chars = h.chars();
    let mut matched = 0i32;
    let mut gaps = 0i32;
    for nc in n.chars() {
        let mut found = false;
        for hc in h_chars.by_ref() {
            if hc == nc {
                found = true;
                matched += 1;
                break;
            }
            gaps += 1;
        }
        if !found {
            return None;
        }
    }
    Some((420 + matched * 8 - gaps * 2).max(50))
}

pub fn search_files(
    query: &str,
    roots: Option<&[PathBuf]>,
    max_candidates: usize,
    budget_ms: u64,
    limit: usize,
) -> FileSearchOutput {
    let t0 = Instant::now();
    let q = query.trim();
    if q.chars().count() < 2 {
        return FileSearchOutput {
            query: q.to_string(),
            items: Vec::new(),
            scanned: 0,
            elapsed_ms: 0,
            truncated: false,
        };
    }

    let search_roots: Vec<PathBuf> = match roots {
        Some(r) if !r.is_empty() => r.to_vec(),
        _ => default_roots(),
    };
    let max_cand = max_candidates.clamp(50, 2000);
    let budget = Duration::from_millis(budget_ms.clamp(100, 3000));
    let deadline = t0 + budget;

    let mut matches: Vec<FileMatch> = Vec::new();
    let mut scanned = 0usize;
    let mut truncated = false;

    'outer: for root in &search_roots {
        if !root.exists() {
            continue;
        }
        let mut builder = WalkBuilder::new(root);
        builder
            .hidden(false)
            .git_ignore(true)
            .git_global(true)
            .git_exclude(true)
            .ignore(true)
            .max_depth(Some(6))
            .filter_entry(|e| {
                let name = e.file_name().to_string_lossy();
                !matches!(
                    name.as_ref(),
                    ".git"
                        | "node_modules"
                        | "target"
                        | ".cache"
                        | "__pycache__"
                        | ".venv"
                        | "dist"
                        | "build"
                )
            });

        for entry_res in builder.build() {
            if scanned.is_multiple_of(64) && Instant::now() >= deadline {
                truncated = true;
                break 'outer;
            }
            let Ok(entry) = entry_res else { continue };
            if entry.depth() == 0 {
                continue;
            }
            scanned += 1;
            let path = entry.path();
            let name = entry.file_name().to_string_lossy().to_string();
            let path_str = path.to_string_lossy().to_string();

            let score = fuzzy_score(q, &name)
                .map(|s| s + 120)
                .or_else(|| fuzzy_score(q, &path_str));
            let Some(score) = score else { continue };

            let meta = entry.metadata().ok();
            let is_dir = meta.as_ref().map(|m| m.is_dir()).unwrap_or(false);
            let size_bytes = meta.as_ref().map(|m| m.len()).unwrap_or(0);
            let modified_ms = meta
                .as_ref()
                .and_then(|m| m.modified().ok())
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as u64)
                .unwrap_or(0);
            let dir = path
                .parent()
                .map(|p| p.to_string_lossy().to_string())
                .unwrap_or_default();
            let ext = path
                .extension()
                .and_then(|s| s.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();

            matches.push(FileMatch {
                path: path_str,
                name,
                dir,
                ext,
                is_dir,
                size_bytes,
                modified_ms,
                score,
            });
            if matches.len() >= max_cand {
                truncated = true;
                break 'outer;
            }
        }
    }

    matches.sort_by(|a, b| {
        b.score
            .cmp(&a.score)
            .then_with(|| b.modified_ms.cmp(&a.modified_ms))
    });
    matches.truncate(limit.clamp(1, 100));

    FileSearchOutput {
        query: q.to_string(),
        items: matches,
        scanned,
        elapsed_ms: t0.elapsed().as_millis() as u64,
        truncated,
    }
}

fn path_to_file_uri(path: &Path) -> String {
    let raw = path.to_string_lossy();
    let mut out = String::from("file://");
    for b in raw.as_bytes() {
        match *b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' | b'/' => {
                out.push(*b as char);
            }
            byte => {
                out.push_str(&format!("%{:02X}", byte));
            }
        }
    }
    out
}

/// Reveal a file or directory in the user's file manager via `org.freedesktop.FileManager1.ShowItems`.
pub fn reveal_file(path: &str) -> Result<(), String> {
    let p = Path::new(path);
    if !p.exists() {
        return Err(format!("path does not exist: {path}"));
    }
    let uri = path_to_file_uri(p);
    let conn = Connection::session().map_err(|e| format!("session D-Bus: {e}"))?;
    conn.call_method(
        Some("org.freedesktop.FileManager1"),
        "/org/freedesktop/FileManager1",
        Some("org.freedesktop.FileManager1"),
        "ShowItems",
        &(vec![uri], ""),
    )
    .map(|_| ())
    .map_err(|e| format!("FileManager1.ShowItems failed: {e}"))
}

/// Safely open a file/directory via XDG Desktop Portal (`org.freedesktop.portal.OpenURI`).
/// Never directly executes arbitrary binaries or shell scripts.
pub fn open_file(path: &str) -> Result<(), String> {
    let p = Path::new(path);
    if !p.exists() {
        return Err(format!("path does not exist: {path}"));
    }
    let file = File::open(p).map_err(|e| format!("open {}: {e}", p.display()))?;
    let conn = Connection::session().map_err(|e| format!("session D-Bus: {e}"))?;
    let opts: HashMap<&str, Value<'_>> = HashMap::new();
    let method = if p.is_dir() {
        "OpenDirectory"
    } else {
        "OpenFile"
    };
    conn.call_method(
        Some("org.freedesktop.portal.Desktop"),
        "/org/freedesktop/portal/desktop",
        Some("org.freedesktop.portal.OpenURI"),
        method,
        &("", Fd::from(file.as_fd()), opts),
    )
    .map(|_| ())
    .map_err(|e| format!("OpenURI.{method} failed: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn empty_and_short_queries_return_empty() {
        assert!(search_files("", None, 100, 200, 10).items.is_empty());
        assert!(search_files("a", None, 100, 200, 10).items.is_empty());
    }

    #[test]
    fn respects_gitignore_and_ranks_exact_match() {
        let dir = env::temp_dir().join(format!("qsua-files-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join(".git")).unwrap();
        fs::write(dir.join(".gitignore"), "ignored_secret.txt\n").unwrap();
        fs::write(dir.join("ignored_secret.txt"), "nope").unwrap();
        fs::write(dir.join("report_alpha.md"), "ok").unwrap();
        fs::write(dir.join("my_report_alpha_notes.txt"), "ok").unwrap();

        let out = search_files("report_alpha", Some(&[dir.clone()]), 100, 500, 10);
        assert_eq!(out.items.len(), 2);
        assert_eq!(out.items[0].name, "report_alpha.md");

        let ignored = search_files("ignored_secret", Some(&[dir.clone()]), 100, 500, 10);
        assert!(ignored.items.is_empty(), "gitignored file must not appear");

        let _ = fs::remove_dir_all(&dir);
    }
}
