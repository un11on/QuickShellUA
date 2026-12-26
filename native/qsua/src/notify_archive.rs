//! Lightweight text-only notification archive stored atomically in
//! `$XDG_STATE_HOME/quickshellua/notify_archive.json` (0600, max 500 entries).
//! Never stores raw `image-data` or binary blobs.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value as JsonValue};
use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

pub const MAX_ARCHIVE_ITEMS: usize = 500;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ArchiveEntry {
    pub id: u64,
    pub ts: u64,
    pub app_name: String,
    pub summary: String,
    pub body: String,
    pub urgency: i32,
    pub category: String,
}

pub struct NotifyArchiveStore {
    path: PathBuf,
    entries: Mutex<Vec<ArchiveEntry>>,
}

impl NotifyArchiveStore {
    pub fn default_path() -> PathBuf {
        if let Ok(state) = env::var("XDG_STATE_HOME") {
            if !state.trim().is_empty() {
                return PathBuf::from(state)
                    .join("quickshellua")
                    .join("notify_archive.json");
            }
        }
        let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
        PathBuf::from(home)
            .join(".local")
            .join("state")
            .join("quickshellua")
            .join("notify_archive.json")
    }

    pub fn open_default() -> Self {
        Self::open(Self::default_path())
    }

    pub fn open(path: PathBuf) -> Self {
        let loaded = fs::read_to_string(&path)
            .ok()
            .and_then(|raw| serde_json::from_str::<Vec<ArchiveEntry>>(&raw).ok())
            .unwrap_or_default();
        Self {
            path,
            entries: Mutex::new(loaded),
        }
    }

    fn save_locked(path: &Path, items: &[ArchiveEntry]) -> Result<(), String> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
        }
        let data = serde_json::to_string(items).map_err(|e| format!("serialize: {e}"))?;
        let tmp = path.with_extension(format!("tmp.{}", std::process::id()));
        let mut f = OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(true)
            .mode(0o600)
            .open(&tmp)
            .map_err(|e| format!("open tmp: {e}"))?;
        f.write_all(data.as_bytes())
            .map_err(|e| format!("write tmp: {e}"))?;
        f.sync_all().ok();
        drop(f);
        fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600))
            .map_err(|e| format!("chmod 0600: {e}"))?;
        fs::rename(&tmp, path).map_err(|e| format!("rename: {e}"))?;
        Ok(())
    }

    fn clamp_str(s: &str, max_chars: usize) -> String {
        let trimmed = s.trim();
        if trimmed.chars().count() <= max_chars {
            trimmed.to_string()
        } else {
            trimmed.chars().take(max_chars).collect()
        }
    }

    pub fn append(&self, args: &JsonValue) -> Result<JsonValue, String> {
        let now_ms = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);
        let id = args.get("id").and_then(|v| v.as_u64()).unwrap_or(now_ms);
        let ts = args.get("ts").and_then(|v| v.as_u64()).unwrap_or(now_ms);
        let app_name = Self::clamp_str(
            args.get("appName").and_then(|v| v.as_str()).unwrap_or(""),
            80,
        );
        let summary = Self::clamp_str(
            args.get("summary").and_then(|v| v.as_str()).unwrap_or(""),
            200,
        );
        let body = Self::clamp_str(
            args.get("body").and_then(|v| v.as_str()).unwrap_or(""),
            1000,
        );
        let urgency = args.get("urgency").and_then(|v| v.as_i64()).unwrap_or(1) as i32;
        let category = Self::clamp_str(
            args.get("category").and_then(|v| v.as_str()).unwrap_or(""),
            64,
        );

        let entry = ArchiveEntry {
            id,
            ts,
            app_name,
            summary,
            body,
            urgency,
            category,
        };

        let mut guard = self.entries.lock().map_err(|_| "lock poisoned".to_string())?;
        // Deduplicate by id (replace existing entry if same id)
        if let Some(pos) = guard.iter().position(|e| e.id == entry.id) {
            guard[pos] = entry;
        } else {
            guard.insert(0, entry);
        }
        guard.sort_by(|a, b| b.ts.cmp(&a.ts).then_with(|| b.id.cmp(&a.id)));
        if guard.len() > MAX_ARCHIVE_ITEMS {
            guard.truncate(MAX_ARCHIVE_ITEMS);
        }
        let total = guard.len();
        Self::save_locked(&self.path, &guard)?;
        Ok(json!({ "ok": true, "total": total }))
    }

    pub fn page(&self, offset: usize, limit: usize, query: Option<&str>) -> Result<JsonValue, String> {
        let guard = self.entries.lock().map_err(|_| "lock poisoned".to_string())?;
        let q = query.map(|s| s.trim().to_lowercase()).unwrap_or_default();
        let filtered: Vec<&ArchiveEntry> = if q.is_empty() {
            guard.iter().collect()
        } else {
            guard
                .iter()
                .filter(|e| {
                    e.app_name.to_lowercase().contains(&q)
                        || e.summary.to_lowercase().contains(&q)
                        || e.body.to_lowercase().contains(&q)
                        || e.category.to_lowercase().contains(&q)
                })
                .collect()
        };
        let total = filtered.len();
        let cap = limit.clamp(1, 200);
        let slice: Vec<&ArchiveEntry> = filtered.into_iter().skip(offset).take(cap).collect();
        Ok(json!({
            "items": slice,
            "total": total,
            "offset": offset,
            "limit": cap,
        }))
    }

    pub fn remove(&self, id: u64) -> Result<JsonValue, String> {
        let mut guard = self.entries.lock().map_err(|_| "lock poisoned".to_string())?;
        let before = guard.len();
        guard.retain(|e| e.id != id);
        let removed = before != guard.len();
        if removed {
            Self::save_locked(&self.path, &guard)?;
        }
        Ok(json!({ "removed": removed, "total": guard.len() }))
    }

    pub fn clear(&self) -> Result<JsonValue, String> {
        let mut guard = self.entries.lock().map_err(|_| "lock poisoned".to_string())?;
        let cleared = guard.len();
        guard.clear();
        Self::save_locked(&self.path, &guard)?;
        Ok(json!({ "cleared": cleared, "total": 0 }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::MetadataExt;

    fn temp_store(tag: &str) -> (PathBuf, NotifyArchiveStore) {
        let dir = env::temp_dir().join(format!("qsua-notify-arch-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let path = dir.join("notify_archive.json");
        let store = NotifyArchiveStore::open(path.clone());
        (dir, store)
    }

    #[test]
    fn append_dedup_paginate_filter_and_clear() {
        let (dir, store) = temp_store("basic");
        store
            .append(&json!({ "id": 1, "ts": 1000, "appName": "Firefox", "summary": "Download done", "body": "iso ready", "urgency": 1 }))
            .unwrap();
        store
            .append(&json!({ "id": 2, "ts": 2000, "appName": "Telegram", "summary": "Hello", "body": "World", "urgency": 2 }))
            .unwrap();
        // Duplicate id=1 updates in place
        store
            .append(&json!({ "id": 1, "ts": 3000, "appName": "Firefox", "summary": "Updated", "body": "iso v2", "urgency": 1 }))
            .unwrap();

        let p = store.page(0, 10, None).unwrap();
        assert_eq!(p["total"], 2);
        assert_eq!(p["items"][0]["id"], 1);
        assert_eq!(p["items"][0]["summary"], "Updated");
        assert_eq!(p["items"][1]["id"], 2);

        let filtered = store.page(0, 10, Some("tele")).unwrap();
        assert_eq!(filtered["total"], 1);
        assert_eq!(filtered["items"][0]["appName"], "Telegram");

        let meta = fs::metadata(dir.join("notify_archive.json")).unwrap();
        assert_eq!(meta.mode() & 0o777, 0o600);

        let rm = store.remove(2).unwrap();
        assert_eq!(rm["removed"], true);
        assert_eq!(rm["total"], 1);

        let clr = store.clear().unwrap();
        assert_eq!(clr["cleared"], 1);
        assert_eq!(store.page(0, 10, None).unwrap()["total"], 0);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn enforces_max_500_limit() {
        let (dir, store) = temp_store("limit");
        for i in 1..=(MAX_ARCHIVE_ITEMS as u64 + 15) {
            store
                .append(&json!({ "id": i, "ts": i * 10, "appName": "App", "summary": format!("N{i}") }))
                .unwrap();
        }
        let p = store.page(0, 20, None).unwrap();
        assert_eq!(p["total"], MAX_ARCHIVE_ITEMS);
        assert_eq!(p["items"][0]["id"], MAX_ARCHIVE_ITEMS as u64 + 15);
        let _ = fs::remove_dir_all(&dir);
    }
}
