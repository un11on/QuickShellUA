mod auth;
mod cli;
mod comp;
mod daemon;
mod desktop;
mod doctor;
mod http;
mod keystroke;
mod notes;
mod notify_archive;
pub mod paths;
mod perf;
mod rpc;

use std::env;
use std::path::Path;
use std::process;

const VERSION: &str = env!("CARGO_PKG_VERSION");

fn print_help() {
    println!("qsua {VERSION} — unified multi-call native Rust backend for QuickShellUA");
    println!();
    println!("Usage:");
    println!("  qsua daemon                              Unified multiplexed daemon (hypr + ctrl + media + sysmon + clip)");
    println!("  qsua wall <scan|apply|palette ...>       Wallpaper scanner, thumbnailer, applier & WCAG palette generator");
    println!("  qsua palette <path> [--harmony ...]      Fast 4-harmony wallpaper palette generator + optional Kitty/GTK sync");
    println!("  qsua wallpaper-luma <path> [--json]      Single-pass WCAG relative luminance of 5 edge strips (bar + dock)");
    println!("  qsua desktop <list|watch|trash|...>      Interactive desktop folder backend (inotify + Freedesktop Trash)");
    println!("  qsua ipc <target> <method> [args...]     Call active Quickshell IPC target directly");
    println!("  qsua theme <list|current|set|apply ...>  Switch QuickShellUA themes or run Matugen templater");
    println!("  qsua notify <title> [body] [flags]       Send notification (--urgency, --icon, --json)");
    println!("  qsua activity <start|update|stop|list>   Control Smart Capsule live activities from scripts");
    println!("  qsua profile <export|import> <path>      Export/import .qsua-profile without secrets");
    println!("  qsua completions <bash|zsh|fish>         Generate shell autocompletions");
    println!("  qsua sysmon                              Direct /proc & /sys monitoring daemon (NDJSON stdio)");
    println!("  qsua search <apps|launch|record|clipboard ...>  XDG app indexer, launcher, frecency & clipboard helper");
    println!("  qsua clip <daemon|list|set|set-image|copy|delete|pin|clear|status>  Native Wayland clipboard daemon & store");
    println!("  qsua shot <session|capture|qr-file ...>  Native Wayland screenshot studio, color picker & QR scanner");
    println!("  qsua ctrl                                System D-Bus daemon (Wi-Fi, Bluetooth, PowerProfiles, Brightness)");
    println!("  qsua media                               PipeWire-Pulse, MPRIS D-Bus & multi-source Lyrics daemon");
    println!("  qsua wave [flags]                        Terminal TrueColor audio spectrum visualizer (also via 'wave' symlink)");
    println!("  qsua hypr                                Hyprland UNIX-socket IPC & CapsLock/NumLock daemon");
    println!("  qsua comp <focused-output|snapshot|capabilities>  Compositor-agnostic backend query CLI");
    println!("  qsua http <get|post|request|sse>         Native Rust HTTP/SSE client (replaces curl/XHR)");
    println!("  qsua cursor <scan|apply|install|pick|download-collection>  Native cursor theme manager");
    println!("  qsua pkg [--stdin-pass] <detect|updates|search|run>        Native cross-distro package manager");
    println!("  qsua notes <init|read|save|delete|export>                  Atomic UTF-8 Markdown notes storage");
    println!("  qsua doctor [--json] [--no-color]        Diagnose QuickShell, Qt6 ABI, Hyprland, PipeWire, D-Bus & conflicts");
    println!("  qsua keystroke-stream [--shortcuts-only] On-demand evdev keystroke NDJSON stream (0% idle when stopped)");
    println!("  qsua auth [--service <name>]             Verify current user's password via PAM (stdin only, JSON output)");
    println!("  qsua --version | -V                      Show version");
    println!("  qsua --help | -h                         Show this help");
    println!();
    println!("BusyBox symlink aliases: wall-ctl, sysmon-d, search-ctl, ctrl-d, media-d, hypr-d, clip-d, wave");
}

fn dispatch(subcmd: &str, args: &[String]) -> i32 {
    match subcmd {
        "daemon" => daemon::run(args),
        "ipc" => cli::run_ipc(args),
        "wall" | "wall-ctl" => wall_ctl::run(args),
        "palette" => wall_ctl::run_palette_cli(args),
        "wallpaper-luma" => wall_ctl::run_luma_cli(args),
        "desktop" => desktop::run(args),
        "theme" => cli::run_theme(args),
        "notify" => cli::run_notify(args),
        "activity" => cli::run_activity(args),
        "profile" => cli::run_profile(args),
        "completions" => cli::run_completions(args),
        "sysmon" | "sysmon-d" => sysmon_d::run(args),
        "search" | "search-ctl" => search_ctl::run(args),
        "clip" | "clip-d" => clip_d::run(args),
        "shot" | "shot-ctl" => shot_ctl::run(args),
        "ctrl" | "ctrl-d" => ctrl_d::run(args),
        "media" | "media-d" => media_d::run(args),
        "wave" => media_d::run_wave(args),
        "hypr" | "hypr-d" => hypr_d::run(args),
        "comp" => comp::run(args),
        "http" => http::run(args),
        "cursor" => cursor_ctl::run(args),
        "pkg" => pkg_ctl::run(args),
        "notes" => notes::run(args),
        "doctor" => doctor::run(args),
        "keystroke-stream" => keystroke::run(args),
        "auth" => auth::run(args),
        "-V" | "--version" | "version" => {
            println!("qsua {VERSION}");
            0
        }
        "-h" | "--help" | "help" => {
            print_help();
            0
        }
        other => {
            eprintln!("qsua: unknown subcommand '{other}'. Run 'qsua --help' for usage.");
            2
        }
    }
}

fn main() {
    let all_args: Vec<String> = env::args().collect();

    // BusyBox-style argv[0] routing when invoked via symlink (e.g. wall-ctl, sysmon-d, wave, ...)
    if let Some(arg0) = all_args.first() {
        if let Some(base) = Path::new(arg0).file_name().and_then(|s| s.to_str()) {
            if matches!(
                base,
                "wall-ctl" | "sysmon-d" | "search-ctl" | "ctrl-d" | "media-d" | "hypr-d" | "clip-d" | "wave"
            ) {
                let code = dispatch(base, &all_args[1..]);
                process::exit(code);
            }
        }
    }

    if all_args.len() < 2 {
        print_help();
        process::exit(2);
    }

    let code = dispatch(&all_args[1], &all_args[2..]);
    process::exit(code);
}
