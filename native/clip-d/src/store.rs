use crate::sha256::sha256_hex;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs;
use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub const MAX_PAYLOAD_BYTES: usize = 25 * 1024 * 1024; // 25 MiB
pub const DEFAULT_MAX_UNPINNED: usize = 200;
pub const THUMB_MAX_DIM: u32 = 320;
pub const PASSWORD_HINT_MIME: &str = "x-kde-passwordManagerHint";

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipEntry {
    pub id: String,
    pub sha256: String,
    pub kind: String,
    pub mime: String,
    pub preview: String,
    pub size_bytes: u64,
    #[serde(default)]
    pub width: u32,
    #[serde(default)]
    pub height: u32,
    #[serde(default)]
    pub ext: String,
    #[serde(default)]
    pub blob_path: String,
    #[serde(default)]
    pub thumb_path: String,
    pub timestamp_ms: u64,
    #[serde(default)]
    pub pinned: bool,
}

#[derive(Debug, Default, Serialize, Deserialize)]
struct IndexFile {
    version: u32,
    entries: Vec<ClipEntry>,
}

pub fn default_store_dir() -> PathBuf {
    if let Ok(xdg) = std::env::var("XDG_CACHE_HOME") {
        if !xdg.trim().is_empty() {
            return PathBuf::from(xdg).join("qsua/clip");
        }
    }
    if let Ok(home) = std::env::var("HOME") {
        return PathBuf::from(home).join(".cache/qsua/clip");
    }
    PathBuf::from("/tmp/qsua-clip")
}

pub fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Returns true when the Wayland offer advertises a KDE/freedesktop password-manager secret hint.
pub fn has_password_manager_hint(mimes: &[String]) -> bool {
    mimes
        .iter()
        .any(|m| m.eq_ignore_ascii_case(PASSWORD_HINT_MIME))
}

/// Evaluates the received `x-kde-passwordManagerHint` payload.
/// Any payload containing `"secret"` (or empty/unreadable when hint was advertised) is treated as secret.
pub fn is_secret_hint_payload(payload: Option<&[u8]>) -> bool {
    match payload {
        Some(bytes) => {
            let s = String::from_utf8_lossy(bytes).trim().to_ascii_lowercase();
            s == "secret" || s.contains("secret") || s.is_empty()
        }
        None => true,
    }
}

/// Pick the preferred MIME type from an offer's advertised MIME list.
/// Returns `Some((mime, is_image))` or `None` if nothing supported is offered.
pub fn select_best_mime(mimes: &[String]) -> Option<(String, bool)> {
    // Prefer lossless/modern image formats first when copying an image
    for pref in ["image/png", "image/webp", "image/jpeg"] {
        if let Some(m) = mimes.iter().find(|x| x.eq_ignore_ascii_case(pref)) {
            return Some((m.clone(), true));
        }
    }
    // Text formats in preference order
    for pref in ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING"] {
        if let Some(m) = mimes.iter().find(|x| x.eq_ignore_ascii_case(pref)) {
            return Some((m.clone(), false));
        }
    }
    None
}

fn image_ext_for_mime(mime: &str) -> &'static str {
    let low = mime.to_ascii_lowercase();
    if low.contains("png") {
        "png"
    } else if low.contains("webp") {
        "webp"
    } else if low.contains("jpeg") || low.contains("jpg") {
        "jpg"
    } else {
        "bin"
    }
}

fn format_bytes_short(bytes: u64) -> String {
    if bytes < 1024 {
        format!("{bytes} B")
    } else if bytes < 1024 * 1024 {
        format!("{:.1} KiB", bytes as f64 / 1024.0)
    } else {
        format!("{:.1} MiB", bytes as f64 / (1024.0 * 1024.0))
    }
}

fn classify_text_kind(trimmed: &str) -> &'static str {
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        "url"
    } else if trimmed.starts_with('#')
        && (trimmed.len() == 4 || trimmed.len() == 7 || trimmed.len() == 9)
        && trimmed[1..].chars().all(|c| c.is_ascii_hexdigit())
    {
        "color"
    } else {
        "text"
    }
}

fn write_private_file(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let tmp = path.with_extension("tmp");
    let mut f = fs::File::create(&tmp)?;
    let _ = f.set_permissions(fs::Permissions::from_mode(0o600));
    f.write_all(bytes)?;
    f.sync_all()?;
    fs::rename(&tmp, path)?;
    Ok(())
}

pub struct ClipStore {
    root: PathBuf,
    blobs_dir: PathBuf,
    thumbs_dir: PathBuf,
    index_path: PathBuf,
    max_unpinned: usize,
    entries: Vec<ClipEntry>,
}

impl ClipStore {
    pub fn open_default() -> Self {
        Self::open(default_store_dir(), DEFAULT_MAX_UNPINNED)
    }

    pub fn open(root: PathBuf, max_unpinned: usize) -> Self {
        let blobs_dir = root.join("blobs");
        let thumbs_dir = root.join("thumbs");
        let index_path = root.join("index.json");
        let _ = fs::create_dir_all(&blobs_dir);
        let _ = fs::create_dir_all(&thumbs_dir);
        let _ = fs::set_permissions(&root, fs::Permissions::from_mode(0o700));

        let mut entries = fs::read_to_string(&index_path)
            .ok()
            .and_then(|s| serde_json::from_str::<IndexFile>(&s).ok())
            .map(|idx| idx.entries)
            .unwrap_or_default();

        // Filter out entries whose backing blob disappeared
        entries.retain(|e| Path::new(&e.blob_path).is_file());
        Self::sort_entries(&mut entries);

        Self {
            root,
            blobs_dir,
            thumbs_dir,
            index_path,
            max_unpinned,
            entries,
        }
    }

    /// Read-only snapshot load without mutating disk (used by `search-ctl` & offline `clip list`).
    pub fn load_entries_readonly(root: &Path) -> Vec<ClipEntry> {
        let index_path = root.join("index.json");
        let mut entries = fs::read_to_string(&index_path)
            .ok()
            .and_then(|s| serde_json::from_str::<IndexFile>(&s).ok())
            .map(|idx| idx.entries)
            .unwrap_or_default();
        entries.retain(|e| Path::new(&e.blob_path).is_file());
        Self::sort_entries(&mut entries);
        entries
    }

    pub fn entries(&self) -> &[ClipEntry] {
        &self.entries
    }

    pub fn find(&self, id: &str) -> Option<&ClipEntry> {
        self.entries
            .iter()
            .find(|e| e.id == id || e.sha256 == id)
    }

    pub fn read_blob(&self, id: &str) -> Option<(ClipEntry, Vec<u8>)> {
        let entry = self.find(id)?.clone();
        let bytes = fs::read(&entry.blob_path).ok()?;
        Some((entry, bytes))
    }

    fn sort_entries(entries: &mut [ClipEntry]) {
        entries.sort_by(|a, b| {
            b.pinned
                .cmp(&a.pinned)
                .then_with(|| b.timestamp_ms.cmp(&a.timestamp_ms))
        });
    }

    fn save_index(&self) -> std::io::Result<()> {
        let _ = fs::create_dir_all(&self.root);
        let idx = IndexFile {
            version: 1,
            entries: self.entries.clone(),
        };
        let bytes = serde_json::to_vec(&idx)?;
        write_private_file(&self.index_path, &bytes)
    }

    fn enforce_limit(&mut self) {
        let mut unpinned_seen = 0usize;
        self.entries.retain(|e| {
            if e.pinned {
                true
            } else {
                unpinned_seen += 1;
                unpinned_seen <= self.max_unpinned
            }
        });
    }

    /// Remove blob/thumb files not referenced by any entry in `index.json`.
    pub fn gc_orphans(&self) -> usize {
        let mut live_blobs: HashSet<String> = HashSet::new();
        let mut live_thumbs: HashSet<String> = HashSet::new();
        for e in &self.entries {
            if let Some(n) = Path::new(&e.blob_path).file_name() {
                live_blobs.insert(n.to_string_lossy().into_owned());
            }
            if !e.thumb_path.is_empty() {
                if let Some(n) = Path::new(&e.thumb_path).file_name() {
                    live_thumbs.insert(n.to_string_lossy().into_owned());
                }
            }
        }
        let mut removed = 0usize;
        for (dir, live) in [(&self.blobs_dir, &live_blobs), (&self.thumbs_dir, &live_thumbs)] {
            if let Ok(rd) = fs::read_dir(dir) {
                for ent in rd.flatten() {
                    let fname = ent.file_name().to_string_lossy().into_owned();
                    if !live.contains(&fname) && fs::remove_file(ent.path()).is_ok() {
                        removed += 1;
                    }
                }
            }
        }
        removed
    }

    /// Store a clipboard payload (text or image). Returns `Ok(Some(entry))` if stored/bumped,
    /// or `Ok(None)` if ignored (empty/whitespace text or > 25 MiB).
    pub fn store_payload(
        &mut self,
        mime: &str,
        bytes: &[u8],
        ts_override: Option<u64>,
    ) -> std::io::Result<Option<ClipEntry>> {
        if bytes.is_empty() || bytes.len() > MAX_PAYLOAD_BYTES {
            return Ok(None);
        }
        let is_image = mime.to_ascii_lowercase().starts_with("image/");
        if !is_image {
            let text = String::from_utf8_lossy(bytes);
            if text.trim().is_empty() {
                return Ok(None);
            }
        }

        let sha = sha256_hex(bytes);
        let ts = ts_override.unwrap_or_else(now_ms);

        // Deduplicate by SHA-256: bump timestamp and bubble to top without duplicating
        if let Some(existing) = self.entries.iter_mut().find(|e| e.sha256 == sha) {
            existing.timestamp_ms = ts;
            let updated = existing.clone();
            Self::sort_entries(&mut self.entries);
            self.save_index()?;
            return Ok(Some(updated));
        }

        let id = sha[..16].to_string();
        let blob_path = self.blobs_dir.join(format!("{sha}.bin"));
        if !blob_path.is_file() {
            write_private_file(&blob_path, bytes)?;
        }

        let (kind, preview, width, height, ext, thumb_path) = if is_image {
            let ext_str = image_ext_for_mime(mime).to_string();
            let (w, h, thumb_str) = self.generate_thumbnail(&sha, bytes);
            let dims = if w > 0 && h > 0 {
                format!("{w}×{h} · ")
            } else {
                String::new()
            };
            let prev = format!(
                "{} {}{}",
                ext_str.to_ascii_uppercase(),
                dims,
                format_bytes_short(bytes.len() as u64)
            );
            ("image".to_string(), prev, w, h, ext_str, thumb_str)
        } else {
            let text = String::from_utf8_lossy(bytes);
            let trimmed = text.trim();
            let k = classify_text_kind(trimmed).to_string();
            // Compact preview (single line, max 240 chars)
            let compact: String = text
                .chars()
                .map(|c| if c == '\r' || c == '\n' || c == '\t' { ' ' } else { c })
                .take(240)
                .collect();
            (k, compact.trim().to_string(), 0, 0, String::new(), String::new())
        };

        let entry = ClipEntry {
            id,
            sha256: sha,
            kind,
            mime: mime.to_string(),
            preview,
            size_bytes: bytes.len() as u64,
            width,
            height,
            ext,
            blob_path: blob_path.to_string_lossy().into_owned(),
            thumb_path,
            timestamp_ms: ts,
            pinned: false,
        };

        self.entries.insert(0, entry.clone());
        Self::sort_entries(&mut self.entries);
        self.enforce_limit();
        self.save_index()?;
        let _ = self.gc_orphans();
        Ok(Some(entry))
    }

    fn generate_thumbnail(&self, sha: &str, bytes: &[u8]) -> (u32, u32, String) {
        let thumb_path = self.thumbs_dir.join(format!("{sha}.png"));
        let Ok(img) = image::load_from_memory(bytes) else {
            return (0, 0, String::new());
        };
        let w = img.width();
        let h = img.height();
        if !thumb_path.is_file() {
            let resized = if w > THUMB_MAX_DIM || h > THUMB_MAX_DIM {
                img.resize(
                    THUMB_MAX_DIM,
                    THUMB_MAX_DIM,
                    image::imageops::FilterType::Triangle,
                )
            } else {
                img
            };
            let mut png_buf = std::io::Cursor::new(Vec::new());
            if resized
                .write_to(&mut png_buf, image::ImageFormat::Png)
                .is_ok()
            {
                let _ = write_private_file(&thumb_path, &png_buf.into_inner());
            }
        }
        let path_str = if thumb_path.is_file() {
            thumb_path.to_string_lossy().into_owned()
        } else {
            String::new()
        };
        (w, h, path_str)
    }

    pub fn bump(&mut self, id: &str) -> Option<ClipEntry> {
        let ts = now_ms();
        let pos = self
            .entries
            .iter()
            .position(|e| e.id == id || e.sha256 == id)?;
        self.entries[pos].timestamp_ms = ts;
        let updated = self.entries[pos].clone();
        Self::sort_entries(&mut self.entries);
        let _ = self.save_index();
        Some(updated)
    }

    pub fn delete(&mut self, id: &str) -> bool {
        let before = self.entries.len();
        self.entries.retain(|e| e.id != id && e.sha256 != id);
        if self.entries.len() == before {
            return false;
        }
        let _ = self.save_index();
        let _ = self.gc_orphans();
        true
    }

    pub fn toggle_pin(&mut self, id: &str) -> Option<bool> {
        let entry = self
            .entries
            .iter_mut()
            .find(|e| e.id == id || e.sha256 == id)?;
        entry.pinned = !entry.pinned;
        let new_state = entry.pinned;
        Self::sort_entries(&mut self.entries);
        let _ = self.save_index();
        Some(new_state)
    }

    pub fn clear(&mut self, include_pinned: bool) -> usize {
        let before = self.entries.len();
        if include_pinned {
            self.entries.clear();
        } else {
            self.entries.retain(|e| e.pinned);
        }
        let removed = before.saturating_sub(self.entries.len());
        let _ = self.save_index();
        let _ = self.gc_orphans();
        removed
    }

    /// Materialize an image entry into a clean extension-bearing file under
    /// `$XDG_RUNTIME_DIR/qsua/drag/` so external Wayland apps accept `text/uri-list`
    /// drag-and-drop cleanly, while pruning stale drag files older than 15 minutes.
    pub fn materialize_drag_file(&self, id: &str) -> Result<PathBuf, String> {
        let Some((entry, bytes)) = self.read_blob(id) else {
            return Err("entry not found".to_string());
        };
        if entry.kind != "image" {
            return Err("entry is not an image".to_string());
        }

        let drag_dir = drag_cache_dir();
        fs::create_dir_all(&drag_dir).map_err(|e| format!("create drag dir: {e}"))?;
        let _ = fs::set_permissions(&drag_dir, fs::Permissions::from_mode(0o700));
        prune_stale_drag_files(&drag_dir);

        let ext = match entry.ext.to_ascii_lowercase().as_str() {
            "png" | "jpg" | "jpeg" | "webp" => entry.ext.to_ascii_lowercase(),
            _ => "png".to_string(),
        };
        let safe_id: String = entry
            .id
            .chars()
            .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
            .take(32)
            .collect();
        let file_name = format!(
            "clip-{}.{}",
            if safe_id.is_empty() { "img" } else { &safe_id },
            ext
        );
        let dest = drag_dir.join(file_name);

        if !dest.is_file() {
            let tmp = drag_dir.join(format!(".tmp-{}-{}", std::process::id(), now_ms()));
            let mut f = fs::File::create(&tmp).map_err(|e| format!("create drag file: {e}"))?;
            f.write_all(&bytes)
                .map_err(|e| format!("write drag file: {e}"))?;
            let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
            fs::rename(&tmp, &dest).map_err(|e| format!("rename drag file: {e}"))?;
        }
        Ok(dest)
    }
}

pub fn drag_cache_dir() -> PathBuf {
    if let Ok(xdg) = std::env::var("XDG_RUNTIME_DIR") {
        if !xdg.trim().is_empty() {
            return PathBuf::from(xdg).join("qsua/drag");
        }
    }
    PathBuf::from(format!("/tmp/qsua-drag-{}", unsafe { libc::geteuid() }))
}

fn prune_stale_drag_files(dir: &Path) {
    let Ok(rd) = fs::read_dir(dir) else { return };
    let now = SystemTime::now();
    let max_age = std::time::Duration::from_secs(15 * 60);
    for entry in rd.flatten() {
        let p = entry.path();
        if !p.is_file() {
            continue;
        }
        if let Ok(meta) = entry.metadata() {
            if let Ok(mtime) = meta.modified() {
                if now.duration_since(mtime).unwrap_or_default() > max_age {
                    let _ = fs::remove_file(&p);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_store_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "qsua-clip-test-{tag}-{}-{}",
            std::process::id(),
            now_ms()
        ));
        let _ = fs::remove_dir_all(&dir);
        dir
    }

    #[test]
    fn dedup_by_sha256_and_bump_to_top() {
        let dir = temp_store_dir("dedup");
        let mut st = ClipStore::open(dir.clone(), 10);

        let a = st
            .store_payload("text/plain;charset=utf-8", b"hello world", Some(100))
            .unwrap()
            .unwrap();
        let b = st
            .store_payload("text/plain;charset=utf-8", b"second item", Some(200))
            .unwrap()
            .unwrap();
        assert_eq!(st.entries().len(), 2);
        assert_eq!(st.entries()[0].id, b.id);

        // Re-copying "hello world" bumps it to top without duplicating
        let a2 = st
            .store_payload("text/plain;charset=utf-8", b"hello world", Some(300))
            .unwrap()
            .unwrap();
        assert_eq!(a2.id, a.id);
        assert_eq!(st.entries().len(), 2);
        assert_eq!(st.entries()[0].id, a.id);
        assert_eq!(st.entries()[0].timestamp_ms, 300);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn limit_preserves_pinned_and_evicts_oldest_unpinned() {
        let dir = temp_store_dir("limit");
        let mut st = ClipStore::open(dir.clone(), 2);

        let p = st
            .store_payload("text/plain", b"pinned secret note", Some(10))
            .unwrap()
            .unwrap();
        assert_eq!(st.toggle_pin(&p.id), Some(true));

        let u1 = st.store_payload("text/plain", b"u1", Some(20)).unwrap().unwrap();
        let u2 = st.store_payload("text/plain", b"u2", Some(30)).unwrap().unwrap();
        let u3 = st.store_payload("text/plain", b"u3", Some(40)).unwrap().unwrap();

        assert_eq!(st.entries().len(), 3); // 1 pinned + 2 unpinned
        assert!(st.find(&p.id).is_some());
        assert!(st.find(&u3.id).is_some());
        assert!(st.find(&u2.id).is_some());
        assert!(st.find(&u1.id).is_none());

        // Clear without --all keeps pinned
        assert_eq!(st.clear(false), 2);
        assert_eq!(st.entries().len(), 1);
        assert!(st.find(&p.id).is_some());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn filters_password_manager_hint_and_whitespace() {
        let mimes = vec![
            "text/plain;charset=utf-8".to_string(),
            "x-kde-passwordManagerHint".to_string(),
        ];
        assert!(has_password_manager_hint(&mimes));
        assert!(is_secret_hint_payload(Some(b"secret")));
        assert!(is_secret_hint_payload(None));
        assert!(!is_secret_hint_payload(Some(b"public")));

        let dir = temp_store_dir("ws");
        let mut st = ClipStore::open(dir.clone(), 10);
        assert!(st.store_payload("text/plain", b"   \n\t ", Some(1)).unwrap().is_none());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn atomic_reload_and_orphan_blob_gc() {
        let dir = temp_store_dir("gc");
        let mut st = ClipStore::open(dir.clone(), 10);
        let e = st
            .store_payload("text/plain;charset=utf-8", "Привіт, QuickShellUA!".as_bytes(), Some(500))
            .unwrap()
            .unwrap();
        let blob_file = PathBuf::from(&e.blob_path);
        assert!(blob_file.is_file());

        // Plant an orphan blob
        let orphan = dir.join("blobs/deadbeef.bin");
        fs::write(&orphan, b"orphan").unwrap();
        assert_eq!(st.gc_orphans(), 1);
        assert!(!orphan.exists());

        // Reload from disk atomically
        let st2 = ClipStore::open(dir.clone(), 10);
        assert_eq!(st2.entries().len(), 1);
        assert_eq!(st2.entries()[0].preview, "Привіт, QuickShellUA!");

        // Delete removes backing blob
        let mut st3 = st2;
        assert!(st3.delete(&e.id));
        assert!(!blob_file.exists());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn clip_page_filters_and_paginates() {
        let dir = temp_store_dir("page");
        let mut st = ClipStore::open(dir.clone(), 20);
        let e1 = st.store_payload("text/plain", b"https://example.com", Some(1)).unwrap().unwrap();
        let _e2 = st.store_payload("text/plain", b"hello world", Some(2)).unwrap().unwrap();
        st.toggle_pin(&e1.id);

        let all = page_entries(st.entries(), 0, 1, None, None);
        assert_eq!(all["total"], 2);
        assert_eq!(all["items"].as_array().unwrap().len(), 1);
        assert_eq!(all["counts"]["pinned"], 1);

        let pinned = page_entries(st.entries(), 0, 10, None, Some("pinned"));
        assert_eq!(pinned["total"], 1);

        let searched = page_entries(st.entries(), 0, 10, Some("hello"), None);
        assert_eq!(searched["total"], 1);
        let _ = fs::remove_dir_all(&dir);
    }
}

pub fn page_entries(
    entries: &[ClipEntry],
    offset: usize,
    limit: usize,
    query: Option<&str>,
    filter: Option<&str>,
) -> serde_json::Value {
    let mut cnt_pinned = 0usize;
    let mut cnt_text = 0usize;
    let mut cnt_image = 0usize;
    for e in entries {
        if e.pinned {
            cnt_pinned += 1;
        }
        if e.kind == "image" {
            cnt_image += 1;
        } else {
            cnt_text += 1;
        }
    }

    let flt = filter.unwrap_or("all").trim().to_lowercase();
    let q = query.map(|s| s.trim().to_lowercase()).unwrap_or_default();
    let filtered: Vec<&ClipEntry> = entries
        .iter()
        .filter(|e| {
            let cat_ok = match flt.as_str() {
                "" | "all" => true,
                "pinned" => e.pinned,
                "image" | "images" => e.kind == "image",
                "text" => e.kind != "image",
                "link" | "links" => e.kind == "link",
                "code" => e.kind == "code",
                "color" | "colors" => e.kind == "color",
                _ => true,
            };
            if !cat_ok {
                return false;
            }
            if q.is_empty() {
                return true;
            }
            e.preview.to_lowercase().contains(&q) || e.mime.to_lowercase().contains(&q)
        })
        .collect();

    let total = filtered.len();
    let cap = limit.clamp(1, 200);
    let items: Vec<&ClipEntry> = filtered.into_iter().skip(offset).take(cap).collect();
    serde_json::json!({
        "items": items,
        "total": total,
        "offset": offset,
        "limit": cap,
        "counts": {
            "all": entries.len(),
            "pinned": cnt_pinned,
            "text": cnt_text,
            "image": cnt_image,
        }
    })
}

pub fn ensure_preview(root: &Path, entry: &ClipEntry, max_w: u32, max_h: u32) -> Result<String, String> {
    if entry.kind != "image" {
        return Err("not an image entry".to_string());
    }
    let mw = max_w.clamp(64, 2560);
    let mh = max_h.clamp(64, 1600);
    if entry.width > 0 && entry.height > 0 && entry.width <= mw && entry.height <= mh {
        return Ok(entry.blob_path.clone());
    }
    if mw <= THUMB_MAX_DIM
        && mh <= THUMB_MAX_DIM
        && !entry.thumb_path.is_empty()
        && Path::new(&entry.thumb_path).is_file()
    {
        return Ok(entry.thumb_path.clone());
    }
    let prev_dir = root.join("previews");
    fs::create_dir_all(&prev_dir).map_err(|e| format!("mkdir previews: {e}"))?;
    let out_path = prev_dir.join(format!("{}_{mw}x{mh}.jpg", entry.sha256));
    if out_path.is_file() {
        return Ok(out_path.to_string_lossy().into_owned());
    }
    let bytes = fs::read(&entry.blob_path).map_err(|e| format!("read blob: {e}"))?;
    let img = image::load_from_memory(&bytes).map_err(|e| format!("decode image: {e}"))?;
    drop(bytes);
    let resized = img.thumbnail(mw, mh).to_rgb8();
    drop(img);
    resized
        .save(&out_path)
        .map_err(|e| format!("save preview: {e}"))?;
    Ok(out_path.to_string_lossy().into_owned())
}
