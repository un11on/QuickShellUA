use serde::Deserialize;
use serde_json::{json, Value as JsonValue};
use std::env;
use std::fs::{self, File};
use std::io::{self, BufRead, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct SaveJob {
    dir: String,
    #[serde(default)]
    note_id: String,
    #[serde(default)]
    content: String,
    #[serde(default)]
    index_json: String,
}

#[derive(Debug, Deserialize)]
struct ExportJob {
    #[serde(default)]
    title: String,
    #[serde(default)]
    content: String,
}

fn safe_basename(raw: &str) -> String {
    Path::new(raw.trim())
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_string()
}

fn ensure_dir_700(dir: &Path) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let _ = fs::set_permissions(dir, fs::Permissions::from_mode(0o700));
    Ok(())
}

fn atomic_write_str(path: &Path, content: &str) -> io::Result<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    let tmp = path.with_extension(format!("tmp.{}", process::id()));
    let write_res = (|| -> io::Result<()> {
        let mut f = File::create(&tmp)?;
        f.write_all(content.as_bytes())?;
        f.flush()?;
        Ok(())
    })();
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    Ok(())
}

fn read_lossy(path: &Path) -> String {
    match fs::read(path) {
        Ok(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
        Err(_) => String::new(),
    }
}

fn make_slug(title: &str) -> String {
    let filtered: String = title
        .chars()
        .filter(|c| c.is_alphanumeric() || *c == '_' || *c == '-' || *c == ' ')
        .collect();
    let trimmed = filtered.trim().replace(' ', "-");
    if trimmed.is_empty() {
        "note".to_string()
    } else {
        trimmed
    }
}

fn cmd_init(args: &[String]) -> i32 {
    let Some(dir_str) = args.first() else {
        eprintln!("qsua notes init: missing directory");
        return 2;
    };
    let dir = Path::new(dir_str);
    let _ = ensure_dir_700(dir);

    let idx_path = dir.join("index.json");
    let mut data = json!({
        "notes": [],
        "activeId": "",
        "fontSize": 13
    });
    if idx_path.is_file() {
        if let Ok(raw) = fs::read_to_string(&idx_path) {
            if let Ok(parsed) = serde_json::from_str::<JsonValue>(&raw) {
                if parsed.is_object() {
                    data = parsed;
                }
            }
        }
    }

    let mut aid = data
        .get("activeId")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    if aid.is_empty() {
        if let Some(first_id) = data
            .get("notes")
            .and_then(|v| v.as_array())
            .and_then(|arr| arr.first())
            .and_then(|n| n.get("id"))
            .and_then(|v| v.as_str())
        {
            aid = first_id.to_string();
        }
    }

    let content = if !aid.is_empty() {
        let base = safe_basename(&aid);
        if !base.is_empty() {
            read_lossy(&dir.join(format!("{base}.md")))
        } else {
            String::new()
        }
    } else {
        String::new()
    };

    let out = json!({
        "data": data,
        "activeId": aid,
        "content": content
    });
    println!("{out}");
    0
}

fn cmd_read(args: &[String]) -> i32 {
    if args.len() < 2 {
        eprintln!("qsua notes read: usage: qsua notes read <dir> <noteId>");
        return 2;
    }
    let dir = Path::new(&args[0]);
    let base = safe_basename(&args[1]);
    if base.is_empty() {
        return 0;
    }
    let path = dir.join(format!("{base}.md"));
    if path.is_file() {
        let text = read_lossy(&path);
        let mut out = io::stdout().lock();
        let _ = out.write_all(text.as_bytes());
        let _ = out.flush();
    }
    0
}

fn cmd_save() -> i32 {
    let mut line = String::new();
    if io::stdin().lock().read_line(&mut line).is_err() {
        return 1;
    }
    let job: SaveJob = match serde_json::from_str(line.trim()) {
        Ok(j) => j,
        Err(e) => {
            eprintln!("qsua notes save: invalid json: {e}");
            return 2;
        }
    };
    let dir = Path::new(&job.dir);
    if let Err(e) = ensure_dir_700(dir) {
        eprintln!("qsua notes save: mkdir failed: {e}");
        return 1;
    }
    let nid = safe_basename(&job.note_id);
    if !nid.is_empty() {
        if let Err(e) = atomic_write_str(&dir.join(format!("{nid}.md")), &job.content) {
            eprintln!("qsua notes save: note write failed: {e}");
            return 1;
        }
    }
    if !job.index_json.is_empty() {
        if let Err(e) = atomic_write_str(&dir.join("index.json"), &job.index_json) {
            eprintln!("qsua notes save: index write failed: {e}");
            return 1;
        }
    }
    0
}

fn cmd_delete(args: &[String]) -> i32 {
    if args.len() < 2 {
        eprintln!("qsua notes delete: usage: qsua notes delete <dir> <noteId>");
        return 2;
    }
    let dir = Path::new(&args[0]);
    let base = safe_basename(&args[1]);
    if !base.is_empty() {
        let path = dir.join(format!("{base}.md"));
        let _ = fs::remove_file(path);
    }
    0
}

fn cmd_export() -> i32 {
    let mut line = String::new();
    if io::stdin().lock().read_line(&mut line).is_err() {
        return 1;
    }
    let job: ExportJob = match serde_json::from_str(line.trim()) {
        Ok(j) => j,
        Err(e) => {
            eprintln!("qsua notes export: invalid json: {e}");
            return 2;
        }
    };
    let home = PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()));
    let docs = home.join("Documents");
    let target_dir = if docs.is_dir() { docs } else { home };
    let slug = make_slug(&job.title);
    let path = target_dir.join(format!("{slug}.md"));
    if let Err(e) = atomic_write_str(&path, &job.content) {
        eprintln!("qsua notes export: write failed: {e}");
        return 1;
    }
    println!("{}", path.display());
    0
}

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage: qsua notes <init|read|save|delete|export> [args]");
        return 2;
    }
    match args[0].as_str() {
        "init" => cmd_init(&args[1..]),
        "read" => cmd_read(&args[1..]),
        "save" => cmd_save(),
        "delete" => cmd_delete(&args[1..]),
        "export" => cmd_export(),
        other => {
            eprintln!("qsua notes: unknown subcommand '{other}'");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn notes_write_read_delete_and_slug() {
        let base = env::temp_dir().join(format!("qsua-notes-test-{}", process::id()));
        let _ = fs::remove_dir_all(&base);
        ensure_dir_700(&base).unwrap();

        let note_path = base.join("n1.md");
        atomic_write_str(&note_path, "# Привіт\n- [x] Готово\n").unwrap();
        assert_eq!(read_lossy(&note_path), "# Привіт\n- [x] Готово\n");

        assert_eq!(cmd_delete(&[base.to_string_lossy().into_owned(), "n1".to_string()]), 0);
        assert!(!note_path.exists());

        assert_eq!(make_slug("Мої нотатки: 2026!"), "Мої-нотатки-2026");
        assert_eq!(make_slug("!!!"), "note");

        let _ = fs::remove_dir_all(&base);
    }
}
