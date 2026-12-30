//! Instant full-text + fuzzy search over QuickShellUA Markdown notes.

use serde::Deserialize;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone)]
pub struct NoteMatch {
    pub id: String,
    pub title: String,
    pub snippet: String,
    pub body: String,
    pub pinned: bool,
    pub score: f64,
}

#[derive(Debug, Deserialize)]
struct NotesIndex {
    #[serde(default)]
    notes: Vec<NoteMeta>,
}

#[derive(Debug, Deserialize)]
struct NoteMeta {
    #[serde(default)]
    id: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    pinned: bool,
}

pub fn default_notes_dir() -> PathBuf {
    if let Ok(qdata) = env::var("QSUA_DATA_DIR") {
        if !qdata.trim().is_empty() {
            return PathBuf::from(qdata).join("notes");
        }
    }
    if let Ok(xdg) = env::var("XDG_DATA_HOME") {
        if !xdg.trim().is_empty() {
            let legacy = PathBuf::from(&xdg).join("quickshell/notes");
            let decl = PathBuf::from(&xdg).join("quickshellua/notes");
            return if !legacy.exists() && decl.exists() {
                decl
            } else {
                legacy
            };
        }
    }
    if let Ok(home) = env::var("HOME") {
        let legacy = PathBuf::from(&home).join(".local/share/quickshell/notes");
        let decl = PathBuf::from(&home).join(".local/share/quickshellua/notes");
        return if !legacy.exists() && decl.exists() {
            decl
        } else {
            legacy
        };
    }
    PathBuf::from("/tmp/quickshell-notes")
}

fn make_snippet(body: &str, query_low: &str) -> String {
    let clean: String = body
        .chars()
        .map(|c| if c == '\n' || c == '\r' || c == '\t' { ' ' } else { c })
        .collect();
    let clean = clean.trim();
    if clean.is_empty() {
        return String::new();
    }
    let lower = clean.to_lowercase();
    if let Some(byte_idx) = lower.find(query_low) {
        let char_idx = lower[..byte_idx].chars().count();
        let chars: Vec<char> = clean.chars().collect();
        let start = char_idx.saturating_sub(24);
        let end = (start + 96).min(chars.len());
        let mut s: String = chars[start..end].iter().collect();
        if start > 0 {
            s = format!("…{s}");
        }
        if end < chars.len() {
            s.push('…');
        }
        return s;
    }
    let head: String = clean.chars().take(90).collect();
    if clean.chars().count() > 90 {
        format!("{head}…")
    } else {
        head
    }
}

pub fn search_notes_in_dir(dir: &Path, query: &str, limit: usize) -> Vec<NoteMatch> {
    let q_trim = query.trim();
    if q_trim.is_empty() || !dir.is_dir() {
        return Vec::new();
    }
    let idx_path = dir.join("index.json");
    let Ok(raw) = fs::read_to_string(&idx_path) else {
        return Vec::new();
    };
    let Ok(idx) = serde_json::from_str::<NotesIndex>(&raw) else {
        return Vec::new();
    };

    let q_low = q_trim.to_lowercase();
    let tokens: Vec<&str> = q_low.split_whitespace().collect();
    let mut matches = Vec::new();

    for meta in idx.notes {
        if meta.id.is_empty() {
            continue;
        }
        let body = fs::read_to_string(dir.join(format!("{}.md", meta.id))).unwrap_or_default();
        let title_low = meta.title.to_lowercase();
        let body_low = body.to_lowercase();

        let mut score = 0.0_f64;
        if title_low == q_low {
            score += 400.0;
        } else if title_low.starts_with(&q_low) {
            score += 300.0;
        } else if title_low.contains(&q_low) {
            score += 220.0;
        }

        if body_low.contains(&q_low) {
            score += 140.0;
        }

        // Token-level match when multi-word query
        if score == 0.0 && tokens.len() > 1 {
            let all_match = tokens
                .iter()
                .all(|t| title_low.contains(t) || body_low.contains(t));
            if all_match {
                score += 110.0;
            }
        }

        if score > 0.0 {
            if meta.pinned {
                score += 15.0;
            }
            let snippet = make_snippet(&body, &q_low);
            matches.push(NoteMatch {
                id: meta.id,
                title: if meta.title.trim().is_empty() {
                    "Untitled".to_string()
                } else {
                    meta.title
                },
                snippet,
                body,
                pinned: meta.pinned,
                score,
            });
        }
    }

    matches.sort_by(|a, b| {
        b.score
            .partial_cmp(&a.score)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| a.title.cmp(&b.title))
    });
    if limit > 0 && matches.len() > limit {
        matches.truncate(limit);
    }
    matches
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn searches_cyrillic_notes_in_title_and_body() {
        let dir = std::env::temp_dir().join(format!("qsua-notes-search-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            dir.join("index.json"),
            r#"{"notes":[{"id":"n1","title":"План релізу QuickShellUA","pinned":true},{"id":"n2","title":"Покупки","pinned":false}]}"#,
        )
        .unwrap();
        fs::write(dir.join("n1.md"), "Перевірити нативний буфер обміну та калькулятор.").unwrap();
        fs::write(dir.join("n2.md"), "Молоко, кава, хліб").unwrap();

        let r1 = search_notes_in_dir(&dir, "калькулятор", 5);
        assert_eq!(r1.len(), 1);
        assert_eq!(r1[0].id, "n1");
        assert!(r1[0].snippet.contains("калькулятор"));

        let r2 = search_notes_in_dir(&dir, "кава", 5);
        assert_eq!(r2.len(), 1);
        assert_eq!(r2[0].id, "n2");

        let _ = fs::remove_dir_all(&dir);
    }
}
