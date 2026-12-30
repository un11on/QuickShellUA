//! CLI subcommand `qsua comp <focused-output|snapshot|capabilities>`.

use serde_json::json;

pub fn run(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("");
    match sub {
        "focused-output" => {
            let backend = compositor::shared_backend();
            if let Some(out) = backend.focused_output() {
                if !out.is_empty() {
                    println!("{out}");
                    return 0;
                }
            }
            1
        }
        "snapshot" => {
            let backend = compositor::shared_backend();
            match backend.snapshot() {
                Ok(snap) => match serde_json::to_string(&snap) {
                    Ok(s) => {
                        println!("{s}");
                        0
                    }
                    Err(e) => {
                        eprintln!("qsua comp snapshot: serialize error: {e}");
                        1
                    }
                },
                Err(e) => {
                    eprintln!("qsua comp snapshot: {e}");
                    1
                }
            }
        }
        "capabilities" => {
            let backend = compositor::shared_backend();
            let payload = json!({
                "backend": backend.name(),
                "capabilities": backend.capabilities(),
            });
            println!("{payload}");
            0
        }
        "-h" | "--help" | "help" | "" => {
            println!("Usage: qsua comp <focused-output|snapshot|capabilities>");
            0
        }
        other => {
            eprintln!("qsua comp: unknown subcommand '{other}'");
            2
        }
    }
}
