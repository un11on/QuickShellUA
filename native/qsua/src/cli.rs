//! Human-friendly CLI subcommands (`ipc`, `theme`, `notify`, `activity`, `profile`, `completions`)
//! for `qsua`, with zero extra crate dependencies (pure Rust for Debian 11 x86_64/aarch64 CI).

use serde_json::{json, Value};
use std::env;
use std::io::{self, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};

fn write_line(s: &str) -> bool {
    let mut out = io::stdout().lock();
    writeln!(out, "{s}").is_ok()
}

fn shell_root_dir() -> PathBuf {
    if let Ok(exe) = env::current_exe() {
        if let Some(parent) = exe.parent().and_then(|p| p.parent()) {
            if parent.join("shell.qml").exists() {
                return parent.to_path_buf();
            }
        }
    }
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(home).join(".config/quickshell")
}

fn find_quickshell_bin() -> Option<&'static str> {
    ["quickshell", "qs"].into_iter().find(|&cand| {
        Command::new(cand)
            .arg("--version")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false)
    })
}

fn call_ipc(target: &str, method: &str, extra_args: &[String]) -> Result<String, String> {
    let bin = find_quickshell_bin()
        .ok_or_else(|| "quickshell binary not found in PATH".to_string())?;
    let mut cmd = Command::new(bin);
    cmd.args(["ipc", "call", target, method]);
    for a in extra_args {
        cmd.arg(a);
    }
    let out = cmd
        .output()
        .map_err(|e| format!("failed to execute '{bin} ipc call': {e}"))?;
    let stdout = String::from_utf8_lossy(&out.stdout).trim().to_string();
    let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
    if !out.status.success() {
        let detail = if !stderr.is_empty() {
            stderr
        } else if !stdout.is_empty() {
            stdout
        } else {
            format!("exit code {}", out.status.code().unwrap_or(1))
        };
        return Err(format!("IPC {target}.{method} failed: {detail}"));
    }
    Ok(stdout)
}

fn parse_json_reply(raw: &str) -> Option<Value> {
    serde_json::from_str::<Value>(raw).ok()
}

// ============================================================================
// 1. `qsua ipc <target> <method> [args...]`
// ============================================================================

pub fn run_ipc(args: &[String]) -> i32 {
    if args.len() < 2 || args[0] == "-h" || args[0] == "--help" {
        eprintln!("Usage: qsua ipc <target> <method> [args...]");
        return if args.first().map(|s| s == "-h" || s == "--help").unwrap_or(false) {
            0
        } else {
            2
        };
    }
    match call_ipc(&args[0], &args[1], &args[2..]) {
        Ok(out) => {
            if !out.is_empty() {
                println!("{out}");
            }
            0
        }
        Err(e) => {
            eprintln!("qsua ipc: {e}");
            1
        }
    }
}

// ============================================================================
// 2. `qsua theme list | current | set <name>` (delegates apply/status/reset to wall-ctl)
// ============================================================================

pub fn run_theme(args: &[String]) -> i32 {
    let Some(first) = args.first().map(String::as_str) else {
        eprintln!("Usage: qsua theme <list|current|set <name>|apply|status|reset> [--json]");
        return 2;
    };
    match first {
        "list" => {
            let as_json = args.iter().any(|a| a == "--json");
            let names_only = args.iter().any(|a| a == "--names-only");
            match call_ipc("theme", "list", &[]) {
                Ok(raw) => {
                    if as_json {
                        println!("{raw}");
                        return 0;
                    }
                    if let Some(val) = parse_json_reply(&raw) {
                        if let Some(arr) = val.get("themes").and_then(|v| v.as_array()) {
                            for item in arr {
                                let name = item.get("name").and_then(|v| v.as_str()).unwrap_or("");
                                if name.is_empty() {
                                    continue;
                                }
                                if names_only {
                                    if !write_line(name) {
                                        return 0;
                                    }
                                } else {
                                    let kind = item.get("kind").and_then(|v| v.as_str()).unwrap_or("normal");
                                    if !write_line(&format!("{name:<28} [{kind}]")) {
                                        return 0;
                                    }
                                }
                            }
                            return 0;
                        }
                    }
                    println!("{raw}");
                    0
                }
                Err(e) => {
                    eprintln!("qsua theme list: {e}");
                    1
                }
            }
        }
        "current" => {
            let as_json = args.iter().any(|a| a == "--json");
            match call_ipc("theme", "current", &[]) {
                Ok(raw) => {
                    if as_json {
                        println!("{raw}");
                        return 0;
                    }
                    if let Some(val) = parse_json_reply(&raw) {
                        if let Some(name) = val.get("name").and_then(|v| v.as_str()) {
                            println!("{name}");
                            return 0;
                        }
                    }
                    println!("{raw}");
                    0
                }
                Err(e) => {
                    eprintln!("qsua theme current: {e}");
                    1
                }
            }
        }
        "set" => {
            let as_json = args.iter().any(|a| a == "--json");
            let name_parts: Vec<&str> = args[1..]
                .iter()
                .filter(|a| a.as_str() != "--json")
                .map(String::as_str)
                .collect();
            let name = name_parts.join(" ");
            if name.trim().is_empty() {
                eprintln!("Usage: qsua theme set <name> [--json]");
                return 2;
            }
            match call_ipc("theme", "set", &[name]) {
                Ok(raw) => {
                    if let Some(val) = parse_json_reply(&raw) {
                        let ok = val.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
                        if !ok {
                            let err = val
                                .get("error")
                                .and_then(|v| v.as_str())
                                .unwrap_or("failed to switch theme");
                            if as_json {
                                println!("{raw}");
                            } else {
                                eprintln!("qsua theme set: {err}");
                            }
                            return 1;
                        }
                        if as_json {
                            println!("{raw}");
                        } else {
                            let applied = val.get("name").and_then(|v| v.as_str()).unwrap_or("");
                            println!("Theme set to: {applied}");
                        }
                        return 0;
                    }
                    println!("{raw}");
                    0
                }
                Err(e) => {
                    eprintln!("qsua theme set: {e}");
                    1
                }
            }
        }
        // Preserve existing wall-ctl Matugen-style theme commands (`apply`, `status`, `reset`, etc.)
        _ => wall_ctl::run_theme(args),
    }
}

// ============================================================================
// 3. `qsua notify <title> [body] [--urgency low|normal|critical] [--icon <name>]`
// ============================================================================

#[derive(Debug, PartialEq, Eq)]
pub struct NotifyArgs {
    pub title: String,
    pub body: String,
    pub urgency: String,
    pub icon: String,
    pub as_json: bool,
}

pub fn parse_notify_args(args: &[String]) -> Result<NotifyArgs, String> {
    let mut positional = Vec::new();
    let mut urgency = "normal".to_string();
    let mut icon = "dialog-information".to_string();
    let mut as_json = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--urgency" | "-u" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    return Err("missing value for --urgency".to_string());
                };
                let lo = val.to_ascii_lowercase();
                if !matches!(lo.as_str(), "low" | "normal" | "critical") {
                    return Err(format!("invalid urgency '{val}' (expected low|normal|critical)"));
                }
                urgency = lo;
            }
            "--icon" | "-i" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    return Err("missing value for --icon".to_string());
                };
                icon = val.clone();
            }
            "--json" => as_json = true,
            other if other.starts_with('-') => {
                return Err(format!("unknown flag '{other}'"));
            }
            other => positional.push(other.to_string()),
        }
        i += 1;
    }

    if positional.is_empty() {
        return Err("Usage: qsua notify <title> [body] [--urgency low|normal|critical] [--icon <name>]".to_string());
    }

    let title = positional[0].clone();
    let body = if positional.len() > 1 {
        positional[1..].join(" ")
    } else {
        String::new()
    };
    Ok(NotifyArgs {
        title,
        body,
        urgency,
        icon,
        as_json,
    })
}

pub fn run_notify(args: &[String]) -> i32 {
    if args.first().map(|s| s == "-h" || s == "--help").unwrap_or(false) {
        println!("Usage: qsua notify <title> [body] [--urgency low|normal|critical] [--icon <name>] [--json]");
        return 0;
    }
    let parsed = match parse_notify_args(args) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("qsua notify: {e}");
            return 2;
        }
    };

    let mut cmd = Command::new("notify-send");
    cmd.args([
        "-a",
        "QuickShellUA",
        "-u",
        &parsed.urgency,
        "-i",
        &parsed.icon,
        &parsed.title,
    ]);
    if !parsed.body.is_empty() {
        cmd.arg(&parsed.body);
    }

    let sent = cmd.status().map(|s| s.success()).unwrap_or(false);
    if sent {
        if parsed.as_json {
            println!(
                "{}",
                json!({ "ok": true, "title": parsed.title, "body": parsed.body, "urgency": parsed.urgency })
            );
        }
        return 0;
    }

    // Fallback via quickshell IPC
    match call_ipc(
        "notify",
        "send",
        &[parsed.title, parsed.body, parsed.urgency, parsed.icon],
    ) {
        Ok(raw) => {
            if parsed.as_json {
                println!("{raw}");
            }
            0
        }
        Err(e) => {
            eprintln!("qsua notify: {e}");
            1
        }
    }
}

// ============================================================================
// 4. `qsua activity start|update|stop|list`
// ============================================================================

pub fn build_activity_payload(
    id: Option<&str>,
    title: Option<&str>,
    flags: &[String],
) -> Result<(Value, bool), String> {
    let mut obj = serde_json::Map::new();
    if let Some(id_val) = id {
        obj.insert("id".to_string(), json!(id_val));
    }
    if let Some(t_val) = title {
        obj.insert("title".to_string(), json!(t_val));
    }
    let mut as_json = false;
    let mut i = 0;
    while i < flags.len() {
        match flags[i].as_str() {
            "--title" => {
                i += 1;
                let v = flags.get(i).ok_or("missing value for --title")?;
                obj.insert("title".to_string(), json!(v));
            }
            "--subtitle" | "--detail" => {
                i += 1;
                let v = flags.get(i).ok_or("missing value for --subtitle")?;
                obj.insert("detail".to_string(), json!(v));
            }
            "--progress" | "-p" => {
                i += 1;
                let v = flags.get(i).ok_or("missing value for --progress")?;
                let num: f64 = v
                    .parse()
                    .map_err(|_| format!("invalid progress '{v}' (expected 0..100)"))?;
                let norm = if num > 1.0 {
                    (num / 100.0).clamp(0.0, 1.0)
                } else {
                    num.clamp(0.0, 1.0)
                };
                obj.insert("progress".to_string(), json!(norm));
            }
            "--icon" | "--glyph" => {
                i += 1;
                let v = flags.get(i).ok_or("missing value for --icon")?;
                obj.insert("glyph".to_string(), json!(v));
            }
            "--json" => as_json = true,
            other => return Err(format!("unknown flag '{other}'")),
        }
        i += 1;
    }
    Ok((Value::Object(obj), as_json))
}

pub fn run_activity(args: &[String]) -> i32 {
    let Some(sub) = args.first().map(String::as_str) else {
        eprintln!("Usage: qsua activity <start|update|stop|list> ...");
        return 2;
    };
    match sub {
        "-h" | "--help" => {
            println!("Usage:");
            println!("  qsua activity start <id> <title> [--subtitle <text>] [--progress 0..100] [--icon <glyph>] [--json]");
            println!("  qsua activity update <id> [--title <text>] [--subtitle <text>] [--progress 0..100] [--icon <glyph>] [--json]");
            println!("  qsua activity stop <id> [--json]");
            println!("  qsua activity list [--json]");
            0
        }
        "start" => {
            if args.len() < 3 {
                eprintln!("Usage: qsua activity start <id> <title> [--subtitle ...] [--progress 0..100] [--icon ...]");
                return 2;
            }
            let (payload, as_json) = match build_activity_payload(Some(&args[1]), Some(&args[2]), &args[3..]) {
                Ok(v) => v,
                Err(e) => {
                    eprintln!("qsua activity start: {e}");
                    return 2;
                }
            };
            match call_ipc("activity", "start", &[payload.to_string()]) {
                Ok(raw) => {
                    if as_json {
                        println!("{raw}");
                    } else {
                        println!("Activity '{}' started", args[1]);
                    }
                    0
                }
                Err(e) => {
                    eprintln!("qsua activity start: {e}");
                    1
                }
            }
        }
        "update" => {
            if args.len() < 2 {
                eprintln!("Usage: qsua activity update <id> [--title ...] [--subtitle ...] [--progress 0..100]");
                return 2;
            }
            let (payload, as_json) = match build_activity_payload(None, None, &args[2..]) {
                Ok(v) => v,
                Err(e) => {
                    eprintln!("qsua activity update: {e}");
                    return 2;
                }
            };
            match call_ipc("activity", "update", &[args[1].clone(), payload.to_string()]) {
                Ok(raw) => {
                    if as_json {
                        println!("{raw}");
                    } else {
                        println!("Activity '{}' updated", args[1]);
                    }
                    0
                }
                Err(e) => {
                    eprintln!("qsua activity update: {e}");
                    1
                }
            }
        }
        "stop" => {
            if args.len() < 2 {
                eprintln!("Usage: qsua activity stop <id> [--json]");
                return 2;
            }
            let as_json = args.iter().any(|a| a == "--json");
            match call_ipc("activity", "dismiss", &[args[1].clone()]) {
                Ok(raw) => {
                    if as_json {
                        println!("{raw}");
                    } else {
                        println!("Activity '{}' stopped", args[1]);
                    }
                    0
                }
                Err(e) => {
                    eprintln!("qsua activity stop: {e}");
                    1
                }
            }
        }
        "list" => {
            let as_json = args.iter().any(|a| a == "--json");
            match call_ipc("activity", "list", &[]) {
                Ok(raw) => {
                    if as_json {
                        println!("{raw}");
                        return 0;
                    }
                    if let Some(val) = parse_json_reply(&raw) {
                        if let Some(items) = val.get("items").and_then(|v| v.as_array()) {
                            if items.is_empty() {
                                println!("No active activities");
                            } else {
                                for it in items {
                                    let id = it.get("id").and_then(|v| v.as_str()).unwrap_or("");
                                    let title = it.get("title").and_then(|v| v.as_str()).unwrap_or("");
                                    let prog = it.get("progress").and_then(|v| v.as_f64()).unwrap_or(-1.0);
                                    if prog >= 0.0 {
                                        println!("{id:<16} {title} ({:.0}%)", prog * 100.0);
                                    } else {
                                        println!("{id:<16} {title}");
                                    }
                                }
                            }
                            return 0;
                        }
                    }
                    println!("{raw}");
                    0
                }
                Err(e) => {
                    eprintln!("qsua activity list: {e}");
                    1
                }
            }
        }
        other => {
            eprintln!("qsua activity: unknown action '{other}' (expected start|update|stop|list)");
            2
        }
    }
}

// ============================================================================
// 5. `qsua profile export <path> | import <path>`
// ============================================================================

pub fn run_profile(args: &[String]) -> i32 {
    if args.len() < 2 || args[0] == "-h" || args[0] == "--help" {
        eprintln!("Usage: qsua profile <export|import> <path> [--json]");
        return if args.first().map(|s| s == "-h" || s == "--help").unwrap_or(false) {
            0
        } else {
            2
        };
    }
    let action = args[0].as_str();
    if action != "export" && action != "import" {
        eprintln!("qsua profile: unknown action '{action}' (expected export|import)");
        return 2;
    }
    let path = &args[1];
    let as_json = args.iter().any(|a| a == "--json");
    let script = shell_root_dir().join("scripts/profile_io.py");
    if !script.exists() {
        eprintln!("qsua profile: helper script not found at {}", script.display());
        return 1;
    }

    let out = match Command::new("python3")
        .arg(&script)
        .arg(action)
        .arg(path)
        .output()
    {
        Ok(o) => o,
        Err(e) => {
            eprintln!("qsua profile: failed to run python3: {e}");
            return 1;
        }
    };

    let stdout = String::from_utf8_lossy(&out.stdout).trim().to_string();
    let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
    if !out.status.success() {
        eprintln!(
            "qsua profile {action} failed: {}",
            if !stderr.is_empty() { stderr } else { stdout }
        );
        return out.status.code().unwrap_or(1);
    }

    if action == "import" {
        let _ = call_ipc("config", "reload", &[]);
    }

    if as_json {
        if !stdout.is_empty() {
            println!("{stdout}");
        } else {
            println!("{}", json!({ "ok": true, "action": action, "path": path }));
        }
    } else if !stdout.is_empty() {
        println!("{stdout}");
    } else {
        println!("Profile {action} completed: {path}");
    }
    0
}

// ============================================================================
// 6. `qsua completions <bash|zsh|fish>`
// ============================================================================

pub fn generate_completions(shell: &str) -> Result<&'static str, String> {
    match shell.trim().to_ascii_lowercase().as_str() {
        "bash" => Ok(BASH_COMPLETIONS),
        "zsh" => Ok(ZSH_COMPLETIONS),
        "fish" => Ok(FISH_COMPLETIONS),
        other => Err(format!(
            "unsupported shell '{other}' (expected bash|zsh|fish)"
        )),
    }
}

pub fn run_completions(args: &[String]) -> i32 {
    let Some(sh) = args.first().map(String::as_str) else {
        eprintln!("Usage: qsua completions <bash|zsh|fish>");
        return 2;
    };
    if sh == "-h" || sh == "--help" {
        println!("Usage: qsua completions <bash|zsh|fish>");
        return 0;
    }
    match generate_completions(sh) {
        Ok(script) => {
            print!("{script}");
            0
        }
        Err(e) => {
            eprintln!("qsua completions: {e}");
            2
        }
    }
}

const BASH_COMPLETIONS: &str = r#"# Bash completions for qsua (QuickShellUA CLI)
_qsua_completions() {
    local cur prev cmd sub
    COMPREPLY=()
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"
    cmd="${COMP_WORDS[1]}"
    sub="${COMP_WORDS[2]}"

    local top_cmds="daemon ipc theme notify activity profile completions doctor shot wall clip ctrl media wave hypr http cursor pkg notes search sysmon keystroke-stream auth --version --help"

    if [[ ${COMP_CWORD} -eq 1 ]]; then
        COMPREPLY=( $(compgen -W "${top_cmds}" -- "${cur}") )
        return 0
    fi

    case "${cmd}" in
        theme)
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=( $(compgen -W "list current set apply status reset" -- "${cur}") )
            elif [[ "${sub}" == "set" ]]; then
                local themes
                themes="$(qsua theme list --names-only 2>/dev/null)"
                local IFS=$'\n'
                COMPREPLY=( $(compgen -W "${themes}" -- "${cur}") )
            fi
            ;;
        activity)
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=( $(compgen -W "start update stop list" -- "${cur}") )
            else
                COMPREPLY=( $(compgen -W "--title --subtitle --progress --icon --json" -- "${cur}") )
            fi
            ;;
        profile)
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=( $(compgen -W "export import" -- "${cur}") )
            else
                COMPREPLY=( $(compgen -f -- "${cur}") )
            fi
            ;;
        notify)
            if [[ "${prev}" == "--urgency" || "${prev}" == "-u" ]]; then
                COMPREPLY=( $(compgen -W "low normal critical" -- "${cur}") )
            else
                COMPREPLY=( $(compgen -W "--urgency --icon --json" -- "${cur}") )
            fi
            ;;
        ipc)
            if [[ ${COMP_CWORD} -eq 2 ]]; then
                COMPREPLY=( $(compgen -W "theme notify activity audio eco ddc vpn safemode magnifier scratchpad dashboard palette clipboard wallpaper workspaceoverview power shot switcher config" -- "${cur}") )
            fi
            ;;
        completions)
            COMPREPLY=( $(compgen -W "bash zsh fish" -- "${cur}") )
            ;;
        doctor)
            COMPREPLY=( $(compgen -W "--json --no-color --memory" -- "${cur}") )
            ;;
    esac
}
complete -F _qsua_completions qsua
"#;

const ZSH_COMPLETIONS: &str = r#"#compdef qsua
# Zsh completions for qsua (QuickShellUA CLI)

_qsua_theme_names() {
    local -a themes
    themes=(${(f)"$(qsua theme list --names-only 2>/dev/null)"})
    _describe -t themes 'theme' themes
}

_qsua() {
    local -a commands
    commands=(
        'daemon:Unified multiplexed backend daemon'
        'ipc:Call Quickshell IPC target directly'
        'theme:List, inspect or switch QuickShellUA themes'
        'notify:Send a notification to QuickShellUA'
        'activity:Control Smart Capsule live activities'
        'profile:Export or import .qsua-profile without secrets'
        'completions:Generate shell completions (bash/zsh/fish)'
        'doctor:Run QuickShellUA diagnostics'
        'shot:Native Wayland screenshot studio'
        'wall:Wallpaper scanner and palette generator'
        'clip:Native Wayland clipboard manager'
        'ctrl:System D-Bus controller'
        'media:PipeWire and MPRIS media daemon'
        'wave:Terminal audio spectrum visualizer'
        'hypr:Hyprland UNIX-socket IPC daemon'
        'http:Native HTTP/SSE client'
        'cursor:Cursor theme manager'
        'pkg:Cross-distro package manager helper'
        'notes:Atomic Markdown notes storage'
        'search:XDG application indexer and launcher'
        'sysmon:System monitoring daemon'
        'keystroke-stream:On-demand evdev keystroke stream'
        'auth:PAM password verification helper'
    )

    if (( CURRENT == 2 )); then
        _describe -t commands 'qsua command' commands
        return
    fi

    case "$words[2]" in
        theme)
            if (( CURRENT == 3 )); then
                _values 'theme action' list current set apply status reset
            elif [[ "$words[3]" == "set" ]]; then
                _qsua_theme_names
            fi
            ;;
        activity)
            if (( CURRENT == 3 )); then
                _values 'activity action' start update stop list
            else
                _arguments '--title[Activity title]:title:' '--subtitle[Subtitle/detail]:text:' '--progress[Progress 0..100]:percent:' '--icon[Nerd Font glyph]:glyph:' '--json[JSON output]'
            fi
            ;;
        profile)
            if (( CURRENT == 3 )); then
                _values 'profile action' export import
            else
                _files
            fi
            ;;
        notify)
            _arguments '(-u --urgency)'{-u,--urgency}'[Urgency level]:level:(low normal critical)' '(-i --icon)'{-i,--icon}'[Icon name]:icon:' '--json[JSON output]'
            ;;
        ipc)
            if (( CURRENT == 3 )); then
                _values 'ipc target' theme notify activity audio eco ddc vpn safemode magnifier scratchpad dashboard palette clipboard wallpaper workspaceoverview power shot switcher config
            fi
            ;;
        completions)
            _values 'shell' bash zsh fish
            ;;
        doctor)
            _arguments '--json[JSON output]' '--no-color[Disable ANSI colors]' '--memory[Memory profile]'
            ;;
    esac
}

compdef _qsua qsua
"#;

const FISH_COMPLETIONS: &str = r#"# Fish completions for qsua (QuickShellUA CLI)
complete -c qsua -f

set -l __qsua_top daemon ipc theme notify activity profile completions doctor shot wall clip ctrl media wave hypr http cursor pkg notes search sysmon keystroke-stream auth

complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a daemon -d "Unified multiplexed backend daemon"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a ipc -d "Call Quickshell IPC target"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a theme -d "List, inspect or switch QuickShellUA themes"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a notify -d "Send notification to QuickShellUA"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a activity -d "Control Smart Capsule live activities"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a profile -d "Export or import .qsua-profile"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a completions -d "Generate shell completions"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a doctor -d "Run diagnostics"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a shot -d "Native Wayland screenshot studio"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a wall -d "Wallpaper scanner & palette generator"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a clip -d "Native Wayland clipboard manager"
complete -c qsua -n "not __fish_seen_subcommand_from $__qsua_top" -a wave -d "Terminal audio spectrum visualizer"

# theme subcommands & dynamic theme names
complete -c qsua -n "__fish_seen_subcommand_from theme; and not __fish_seen_subcommand_from list current set apply status reset" -a "list current set apply status reset"
complete -c qsua -n "__fish_seen_subcommand_from theme; and __fish_seen_subcommand_from set" -a "(qsua theme list --names-only 2>/dev/null)"
complete -c qsua -n "__fish_seen_subcommand_from theme" -l json -d "Output JSON"

# activity subcommands
complete -c qsua -n "__fish_seen_subcommand_from activity; and not __fish_seen_subcommand_from start update stop list" -a "start update stop list"
complete -c qsua -n "__fish_seen_subcommand_from activity" -l title -d "Activity title"
complete -c qsua -n "__fish_seen_subcommand_from activity" -l subtitle -d "Subtitle or detail"
complete -c qsua -n "__fish_seen_subcommand_from activity" -l progress -d "Progress (0..100)"
complete -c qsua -n "__fish_seen_subcommand_from activity" -l icon -d "Icon glyph"
complete -c qsua -n "__fish_seen_subcommand_from activity" -l json -d "Output JSON"

# notify flags
complete -c qsua -n "__fish_seen_subcommand_from notify" -s u -l urgency -x -a "low normal critical" -d "Urgency level"
complete -c qsua -n "__fish_seen_subcommand_from notify" -s i -l icon -r -d "Icon name"
complete -c qsua -n "__fish_seen_subcommand_from notify" -l json -d "Output JSON"

# profile subcommands
complete -c qsua -n "__fish_seen_subcommand_from profile; and not __fish_seen_subcommand_from export import" -a "export import"
complete -c qsua -n "__fish_seen_subcommand_from profile; and __fish_seen_subcommand_from export import" -F

# ipc targets
complete -c qsua -n "__fish_seen_subcommand_from ipc" -a "theme notify activity audio eco ddc vpn safemode magnifier scratchpad dashboard palette clipboard wallpaper workspaceoverview power shot switcher config"

# completions shells
complete -c qsua -n "__fish_seen_subcommand_from completions" -a "bash zsh fish"

# doctor flags
complete -c qsua -n "__fish_seen_subcommand_from doctor" -l json -d "JSON output"
complete -c qsua -n "__fish_seen_subcommand_from doctor" -l no-color -d "Disable ANSI colors"
complete -c qsua -n "__fish_seen_subcommand_from doctor" -l memory -d "Memory profile"
"#;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_notify_args_and_validates_urgency() {
        let ok = parse_notify_args(&[
            "Build".into(),
            "Finished".into(),
            "--urgency".into(),
            "critical".into(),
            "--icon".into(),
            "emblem-ok".into(),
            "--json".into(),
        ])
        .unwrap();
        assert_eq!(ok.title, "Build");
        assert_eq!(ok.body, "Finished");
        assert_eq!(ok.urgency, "critical");
        assert_eq!(ok.icon, "emblem-ok");
        assert!(ok.as_json);

        let bad = parse_notify_args(&["T".into(), "--urgency".into(), "urgent".into()]);
        assert!(bad.is_err());
    }

    #[test]
    fn builds_activity_payload_normalizing_percent() {
        let (val, as_json) = build_activity_payload(
            Some("ci-1"),
            Some("Building"),
            &[
                "--subtitle".into(),
                "Step 2".into(),
                "--progress".into(),
                "60".into(),
                "--icon".into(),
                "󰑮".into(),
                "--json".into(),
            ],
        )
        .unwrap();
        assert!(as_json);
        assert_eq!(val["id"], "ci-1");
        assert_eq!(val["title"], "Building");
        assert_eq!(val["detail"], "Step 2");
        assert!((val["progress"].as_f64().unwrap() - 0.6).abs() < 0.001);
        assert_eq!(val["glyph"], "󰑮");
    }

    #[test]
    fn generates_completions_for_bash_zsh_fish() {
        assert!(generate_completions("bash").unwrap().contains("_qsua_completions"));
        assert!(generate_completions("zsh").unwrap().contains("#compdef qsua"));
        assert!(generate_completions("fish").unwrap().contains("complete -c qsua"));
        assert!(generate_completions("powershell").is_err());
    }
}
