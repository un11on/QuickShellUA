pub mod direct;
pub mod sha256;
pub mod store;
pub mod wayland;

use serde_json::json;
use std::io::{self, Read};
use std::sync::atomic::AtomicBool;
use std::sync::{mpsc, Arc};

pub fn run_embedded(
    rx: mpsc::Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    wayland::run_embedded(rx, emit, shutdown);
}

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        print_usage();
        return 2;
    }

    match args[0].as_str() {
        "daemon" => wayland::run_daemon(),
        "status" => match wayland::send_ipc(&json!({ "cmd": "status" })) {
            Ok(resp) => {
                println!("{resp}");
                0
            }
            Err(e) => {
                let entries = store::ClipStore::load_entries_readonly(&store::default_store_dir());
                println!(
                    "{}",
                    json!({
                        "ok": false,
                        "daemonRunning": false,
                        "error": e,
                        "total": entries.len(),
                    })
                );
                1
            }
        },
        "list" => cmd_list(&args[1..]),
        "set" => cmd_set(&args[1..]),
        "set-image" | "set_image" => cmd_set_image(&args[1..]),
        "copy" => cmd_copy(&args[1..]),
        "delete" => cmd_delete(&args[1..]),
        "pin" => cmd_pin(&args[1..]),
        "clear" => cmd_clear(&args[1..]),
        "-h" | "--help" => {
            print_usage();
            0
        }
        other => {
            eprintln!("clip-d: unknown subcommand '{other}'");
            print_usage();
            2
        }
    }
}

fn print_usage() {
    println!("qsua clip — native Wayland clipboard daemon & history store");
    println!("  qsua clip daemon");
    println!("  qsua clip list [--query <q>] [--limit <N>]");
    println!("  qsua clip set [--mime <mime>] [text | stdin]");
    println!("  qsua clip set-image [--mime <mime>] <png_path>");
    println!("  qsua clip copy <id>");
    println!("  qsua clip delete <id>");
    println!("  qsua clip pin <id>");
    println!("  qsua clip clear [--all]");
    println!("  qsua clip status");
}

fn cmd_list(args: &[String]) -> i32 {
    let mut query = String::new();
    let mut limit: usize = 200;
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
                    limit = args[i].parse().unwrap_or(200);
                }
            }
            _ => {}
        }
        i += 1;
    }

    if let Ok(resp) = wayland::send_ipc(&json!({
        "cmd": "list",
        "query": query,
        "limit": limit,
    })) {
        println!("{resp}");
        return 0;
    }

    // Offline fallback: read index.json directly
    let mut items = store::ClipStore::load_entries_readonly(&store::default_store_dir());
    let total = items.len();
    let q = query.trim().to_ascii_lowercase();
    if !q.is_empty() {
        items.retain(|e| e.preview.to_ascii_lowercase().contains(&q));
    }
    if limit > 0 && items.len() > limit {
        items.truncate(limit);
    }
    println!(
        "{}",
        json!({
            "ok": true,
            "total": total,
            "items": items,
        })
    );
    0
}

/// Copy an image file to the Wayland clipboard using the most reliable available
/// backend. Order:
/// 1. Unified `qsua daemon` embedded clip service (`$XDG_RUNTIME_DIR/qsua/daemon.sock`)
/// 2. Legacy standalone clip daemon (`$XDG_RUNTIME_DIR/qsua-clip.sock`)
/// 3. Self-contained Wayland data-control owner (forked background process)
/// 4. `wl-copy --type <mime>` external fallback
pub fn set_image_from_path(path: &str, mime: &str) -> Result<serde_json::Value, String> {
    let m = if mime.trim().is_empty() {
        "image/png"
    } else {
        mime.trim()
    };
    let mut failures: Vec<String> = Vec::new();

    match wayland::set_image_via_daemon(path, m) {
        Ok(val) => return Ok(val),
        Err(e) => failures.push(format!("daemon socket: {e}")),
    }

    match wayland::set_image_via_legacy_socket(path, m) {
        Ok(val) => return Ok(val),
        Err(e) => failures.push(format!("clip socket: {e}")),
    }

    match direct::copy_image_direct(path, m) {
        Ok(()) => {
            return Ok(json!({
                "ok": true,
                "fallback": "wayland-data-control",
            }))
        }
        Err(e) => failures.push(format!("direct wayland: {e}")),
    }

    match set_image_via_wl_copy(path, m) {
        Ok(()) => {
            return Ok(json!({
                "ok": true,
                "fallback": "wl-copy",
            }))
        }
        Err(e) => failures.push(format!("wl-copy: {e}")),
    }

    Err(format!(
        "all clipboard backends failed ({})",
        failures.join("; ")
    ))
}

fn set_image_via_wl_copy(path: &str, mime: &str) -> Result<(), String> {
    use std::process::{Command, Stdio};
    let file = std::fs::File::open(path).map_err(|e| format!("open {path}: {e}"))?;
    let output = Command::new("wl-copy")
        .arg("--type")
        .arg(mime)
        .stdin(Stdio::from(file))
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("spawn wl-copy: {e}"))?;
    if output.status.success() {
        Ok(())
    } else {
        let stderr = String::from_utf8_lossy(&output.stderr);
        let msg = stderr.trim();
        if msg.is_empty() {
            Err(format!("wl-copy exited with {}", output.status))
        } else {
            Err(msg.to_string())
        }
    }
}

fn cmd_set_image(args: &[String]) -> i32 {
    let mut mime = "image/png".to_string();
    let mut path = String::new();
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--mime" {
            i += 1;
            if i < args.len() {
                mime = args[i].clone();
            }
        } else if path.is_empty() {
            path = args[i].clone();
        }
        i += 1;
    }
    if path.is_empty() {
        eprintln!("clip-d: set-image requires <png_path>");
        return 2;
    }
    match set_image_from_path(&path, &mime) {
        Ok(val) => {
            println!("{val}");
            0
        }
        Err(e) => {
            println!("{}", json!({ "ok": false, "error": e }));
            1
        }
    }
}

fn cmd_set(args: &[String]) -> i32 {
    let mut mime = "text/plain;charset=utf-8".to_string();
    let mut text_parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--mime" {
            i += 1;
            if i < args.len() {
                mime = args[i].clone();
            }
        } else {
            text_parts.push(args[i].clone());
        }
        i += 1;
    }

    let text = if !text_parts.is_empty() {
        text_parts.join(" ")
    } else {
        let mut buf = String::new();
        let _ = io::stdin().read_to_string(&mut buf);
        buf
    };

    match wayland::send_ipc(&json!({
        "cmd": "set",
        "mime": mime,
        "text": text,
    })) {
        Ok(resp) => {
            println!("{resp}");
            if resp.contains("\"ok\":true") {
                0
            } else {
                1
            }
        }
        Err(e) => {
            eprintln!("clip-d set: {e}");
            1
        }
    }
}

fn cmd_copy(args: &[String]) -> i32 {
    let Some(id) = args.first() else {
        eprintln!("Usage: qsua clip copy <id>");
        return 2;
    };
    match wayland::send_ipc(&json!({
        "cmd": "copy",
        "id": id,
    })) {
        Ok(resp) => {
            println!("{resp}");
            if resp.contains("\"ok\":true") {
                0
            } else {
                1
            }
        }
        Err(e) => {
            eprintln!("clip-d copy: {e}");
            1
        }
    }
}

fn cmd_delete(args: &[String]) -> i32 {
    let Some(id) = args.first() else {
        eprintln!("Usage: qsua clip delete <id>");
        return 2;
    };
    if let Ok(resp) = wayland::send_ipc(&json!({
        "cmd": "delete",
        "id": id,
    })) {
        println!("{resp}");
        return if resp.contains("\"ok\":true") { 0 } else { 1 };
    }
    let mut st = store::ClipStore::open_default();
    if st.delete(id) {
        println!("{}", json!({ "ok": true, "total": st.entries().len() }));
        0
    } else {
        eprintln!("clip-d delete: entry not found");
        1
    }
}

fn cmd_pin(args: &[String]) -> i32 {
    let Some(id) = args.first() else {
        eprintln!("Usage: qsua clip pin <id>");
        return 2;
    };
    if let Ok(resp) = wayland::send_ipc(&json!({
        "cmd": "pin",
        "id": id,
    })) {
        println!("{resp}");
        return if resp.contains("\"ok\":true") { 0 } else { 1 };
    }
    let mut st = store::ClipStore::open_default();
    if let Some(pinned) = st.toggle_pin(id) {
        println!("{}", json!({ "ok": true, "pinned": pinned }));
        0
    } else {
        eprintln!("clip-d pin: entry not found");
        1
    }
}

fn cmd_clear(args: &[String]) -> i32 {
    let all = args.iter().any(|a| a == "--all");
    if let Ok(resp) = wayland::send_ipc(&json!({
        "cmd": "clear",
        "all": all,
    })) {
        println!("{resp}");
        return if resp.contains("\"ok\":true") { 0 } else { 1 };
    }
    let mut st = store::ClipStore::open_default();
    let _ = st.clear(all);
    println!("{}", json!({ "ok": true, "total": st.entries().len() }));
    0
}
