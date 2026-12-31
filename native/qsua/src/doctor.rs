use serde::Serialize;
use std::collections::HashSet;
use std::env;
use std::fs;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::process::Command;
use zbus::blocking::Connection;

#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
#[serde(rename_all = "UPPERCASE")]
enum Status {
    Ok,
    Warn,
    Fail,
}

#[derive(Debug, Clone, Serialize)]
struct CheckItem {
    id: String,
    category: String,
    status: Status,
    title: String,
    detail: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    fix: Option<String>,
}

#[derive(Debug, Serialize)]
struct Summary {
    ok: usize,
    warn: usize,
    fail: usize,
    total: usize,
}

#[derive(Debug, Serialize)]
struct DoctorReport {
    layout: String,
    summary: Summary,
    checks: Vec<CheckItem>,
}

fn find_in_path(bin: &str) -> Option<PathBuf> {
    let path_var = env::var_os("PATH")?;
    for dir in env::split_paths(&path_var) {
        let p = dir.join(bin);
        if p.is_file() {
            return Some(p);
        }
    }
    None
}

fn aur_helper() -> &'static str {
    if find_in_path("paru").is_some() {
        "paru"
    } else if find_in_path("yay").is_some() {
        "yay"
    } else {
        "paru"
    }
}

fn running_comms() -> HashSet<String> {
    let mut set = HashSet::new();
    let Ok(rd) = fs::read_dir("/proc") else {
        return set;
    };
    for entry in rd.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if !s.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        if let Ok(comm) = fs::read_to_string(entry.path().join("comm")) {
            let c = comm.trim();
            if !c.is_empty() {
                set.insert(c.to_string());
            }
        }
    }
    set
}

fn run_cmd_capture(bin: &str, args: &[&str]) -> Option<(i32, String, String)> {
    let out = Command::new(bin).args(args).output().ok()?;
    Some((
        out.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&out.stdout).to_string(),
        String::from_utf8_lossy(&out.stderr).to_string(),
    ))
}

fn check_quickshell_and_qt(checks: &mut Vec<CheckItem>) {
    let helper = aur_helper();
    let Some(qs_path) = find_in_path("quickshell").or_else(|| find_in_path("qs")) else {
        checks.push(CheckItem {
            id: "quickshell.bin".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Fail,
            title: "QuickShell binary".into(),
            detail: "quickshell not found in PATH".into(),
            fix: Some(format!("{helper} -S --needed quickshell")),
        });
        return;
    };

    let qs_str = qs_path.to_string_lossy().to_string();
    let ver_res = run_cmd_capture(&qs_str, &["--version"]);
    let (ver_code, ver_out, ver_err) = ver_res.unwrap_or((-1, String::new(), String::new()));
    let combined = format!("{ver_out}\n{ver_err}");
    let first_ver = ver_out
        .lines()
        .find(|l| !l.trim().is_empty())
        .unwrap_or("unknown")
        .trim()
        .to_string();

    if ver_code == 0 {
        checks.push(CheckItem {
            id: "quickshell.bin".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Ok,
            title: "QuickShell binary".into(),
            detail: format!("{first_ver} ({qs_str})"),
            fix: None,
        });
    } else {
        checks.push(CheckItem {
            id: "quickshell.bin".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Fail,
            title: "QuickShell binary".into(),
            detail: format!("failed to run --version (exit {ver_code})"),
            fix: Some(format!("{helper} -S --rebuild quickshell-git")),
        });
    }

    // ldd check for missing shared libs
    if let Some((_, ldd_out, _)) = run_cmd_capture("ldd", &[&qs_str]) {
        let missing: Vec<String> = ldd_out
            .lines()
            .filter(|l| l.contains("not found"))
            .map(|l| l.trim().to_string())
            .collect();
        if missing.is_empty() {
            checks.push(CheckItem {
                id: "quickshell.ldd".into(),
                category: "QuickShell & Qt6".into(),
                status: Status::Ok,
                title: "Shared libraries (ldd)".into(),
                detail: "All linked libraries resolved".into(),
                fix: None,
            });
        } else {
            checks.push(CheckItem {
                id: "quickshell.ldd".into(),
                category: "QuickShell & Qt6".into(),
                status: Status::Fail,
                title: "Shared libraries (ldd)".into(),
                detail: format!("Missing: {}", missing.join(", ")),
                fix: Some(format!("{helper} -S --rebuild quickshell-git")),
            });
        }
    }

    // Qt6 ABI compatibility check (Arch / CachyOS)
    let qt_pkg = run_cmd_capture("pacman", &["-Q", "qt6-base"])
        .filter(|(c, _, _)| *c == 0)
        .map(|(_, o, _)| o.trim().to_string());
    let qs_pkg = run_cmd_capture("pacman", &["-Q", "quickshell-git"])
        .filter(|(c, _, _)| *c == 0)
        .or_else(|| run_cmd_capture("pacman", &["-Q", "quickshell"]).filter(|(c, _, _)| *c == 0))
        .map(|(_, o, _)| o.split_whitespace().next().unwrap_or("quickshell-git").to_string())
        .unwrap_or_else(|| "quickshell-git".to_string());

    let abi_mismatch_line = combined.lines().find(|l| {
        l.contains("Cannot mix incompatible Qt library")
            || l.contains("was built against Qt")
            || l.contains("package must be rebuilt")
    });

    if let Some(line) = abi_mismatch_line {
        checks.push(CheckItem {
            id: "quickshell.qt6_abi".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Fail,
            title: "Qt6 ABI compatibility".into(),
            detail: format!(
                "{}{}",
                line.trim(),
                qt_pkg
                    .as_ref()
                    .map(|q| format!(" [{q}]"))
                    .unwrap_or_default()
            ),
            fix: Some(format!("{helper} -S --rebuild {qs_pkg}")),
        });
    } else if let Some(warn_msg) = find_latest_qs_qt_warning() {
        checks.push(CheckItem {
            id: "quickshell.qt6_abi".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Warn,
            title: "Qt6 ABI compatibility".into(),
            detail: format!(
                "{}{}",
                warn_msg,
                qt_pkg
                    .as_ref()
                    .map(|q| format!(" [{q}]"))
                    .unwrap_or_default()
            ),
            fix: Some(format!("{helper} -S --rebuild {qs_pkg}")),
        });
    } else {
        checks.push(CheckItem {
            id: "quickshell.qt6_abi".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Ok,
            title: "Qt6 ABI compatibility".into(),
            detail: qt_pkg.unwrap_or_else(|| "No Qt6 ABI mismatch detected".into()),
            fix: None,
        });
    }
}

fn find_latest_qs_qt_warning() -> Option<String> {
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|x| !x.is_empty())
        .unwrap_or_else(|| format!("/run/user/{}", unsafe { libc::getuid() }));
    let by_id = PathBuf::from(rt).join("quickshell").join("by-id");
    let entries = fs::read_dir(by_id).ok()?;

    let mut newest: Option<(std::time::SystemTime, PathBuf)> = None;
    for entry in entries.flatten() {
        let dir = entry.path();
        let candidate = if dir.join("log.log").is_file() {
            dir.join("log.log")
        } else if dir.join("log.qslog").is_file() {
            dir.join("log.qslog")
        } else {
            continue;
        };
        if let Ok(mtime) = fs::metadata(&candidate).and_then(|m| m.modified()) {
            if newest.as_ref().map(|(t, _)| mtime > *t).unwrap_or(true) {
                newest = Some((mtime, candidate));
            }
        }
    }

    let (_, path) = newest?;
    let mut file = fs::File::open(path).ok()?;
    let mut buf = vec![0u8; 4096];
    let n = std::io::Read::read(&mut file, &mut buf).ok()?;
    let text = String::from_utf8_lossy(&buf[..n]);

    let needle = "Quickshell was built against Qt ";
    if let Some(pos) = text.find(needle) {
        let slice = &text[pos..];
        let end = slice
            .find(['\n', '\r', '\0'])
            .unwrap_or(slice.len());
        let msg = slice[..end].trim();
        if !msg.is_empty() {
            return Some(msg.to_string());
        }
    }
    None
}

fn format_capabilities_summary(caps: &compositor::Capabilities) -> String {
    let mut enabled = Vec::new();
    if caps.workspaces {
        enabled.push("workspaces");
    }
    if caps.special_workspaces {
        enabled.push("specialWorkspaces");
    }
    if caps.window_geometry {
        enabled.push("windowGeometry");
    }
    if caps.fullscreen_state {
        enabled.push("fullscreenState");
    }
    if caps.screencast_event {
        enabled.push("screencastEvent");
    }
    if caps.monitor_apply {
        enabled.push("monitorApply");
    }
    if caps.cursor_zoom {
        enabled.push("cursorZoom");
    }
    if caps.anim_sync {
        enabled.push("animSync");
    }
    if caps.window_thumbnails {
        enabled.push("windowThumbnails");
    }
    if caps.global_shortcuts {
        enabled.push("globalShortcuts");
    }
    if enabled.is_empty() {
        "none".to_string()
    } else {
        enabled.join(", ")
    }
}

fn check_hyprland(checks: &mut Vec<CheckItem>, running: &HashSet<String>) {
    let backend = compositor::shared_backend();
    let backend_name = backend.name();
    let snap = backend.snapshot().ok();
    let caps = snap
        .as_ref()
        .map(|s| s.capabilities)
        .unwrap_or_else(|| backend.capabilities());
    let ver = snap
        .as_ref()
        .map(|s| s.version.trim())
        .filter(|s| !s.is_empty())
        .unwrap_or("unknown");
    let cfg_mode = snap
        .as_ref()
        .map(|s| s.config_mode.as_str())
        .unwrap_or("none");

    checks.push(CheckItem {
        id: "compositor.backend".into(),
        category: "Compositor & Wayland".into(),
        status: if backend_name == "generic" {
            Status::Warn
        } else {
            Status::Ok
        },
        title: "Compositor backend".into(),
        detail: format!(
            "{backend_name} (version: {ver}, mode: {cfg_mode}) — capabilities: [{}]",
            format_capabilities_summary(&caps)
        ),
        fix: if backend_name == "generic" {
            Some("Run inside Hyprland, Niri, or Sway for full workspace & window features".into())
        } else {
            None
        },
    });

    let wayland = env::var("WAYLAND_DISPLAY").ok().filter(|s| !s.is_empty());
    match backend_name {
        "hyprland" => {
            let sig = env::var("HYPRLAND_INSTANCE_SIGNATURE")
                .ok()
                .filter(|s| !s.is_empty());
            if let (Some(wd), Some(ref s)) = (wayland, &sig) {
                let rt = env::var("XDG_RUNTIME_DIR")
                    .ok()
                    .filter(|x| !x.is_empty())
                    .unwrap_or_else(|| format!("/run/user/{}", unsafe { libc::getuid() }));
                let dir = PathBuf::from(&rt).join("hypr").join(s);
                let s1 = UnixStream::connect(dir.join(".socket.sock")).is_ok();
                let s2 = UnixStream::connect(dir.join(".socket2.sock")).is_ok();
                if s1 && s2 {
                    checks.push(CheckItem {
                        id: "hyprland.ipc".into(),
                        category: "Compositor & Wayland".into(),
                        status: Status::Ok,
                        title: "Hyprland IPC sockets".into(),
                        detail: format!("WAYLAND_DISPLAY={wd}, .socket.sock & .socket2.sock reachable"),
                        fix: None,
                    });
                } else {
                    checks.push(CheckItem {
                        id: "hyprland.ipc".into(),
                        category: "Compositor & Wayland".into(),
                        status: Status::Fail,
                        title: "Hyprland IPC sockets".into(),
                        detail: format!(
                            "Socket connect failed (sock1={}, sock2={}) in {}",
                            s1,
                            s2,
                            dir.display()
                        ),
                        fix: Some("Run inside an active Hyprland session".into()),
                    });
                }
            } else {
                checks.push(CheckItem {
                    id: "hyprland.ipc".into(),
                    category: "Compositor & Wayland".into(),
                    status: Status::Fail,
                    title: "Hyprland IPC sockets".into(),
                    detail: "WAYLAND_DISPLAY or HYPRLAND_INSTANCE_SIGNATURE is not set".into(),
                    fix: Some("Launch QuickShellUA inside a Hyprland Wayland session".into()),
                });
            }
        }
        "niri" => {
            let sock = env::var("NIRI_SOCKET").ok().filter(|s| !s.is_empty());
            let ok = sock
                .as_ref()
                .map(|p| UnixStream::connect(p).is_ok())
                .unwrap_or(false);
            checks.push(CheckItem {
                id: "compositor.ipc".into(),
                category: "Compositor & Wayland".into(),
                status: if ok { Status::Ok } else { Status::Fail },
                title: "Niri IPC socket".into(),
                detail: format!(
                    "WAYLAND_DISPLAY={}, NIRI_SOCKET={} ({})",
                    wayland.as_deref().unwrap_or("unset"),
                    sock.as_deref().unwrap_or("unset"),
                    if ok { "reachable" } else { "unreachable" }
                ),
                fix: if ok {
                    None
                } else {
                    Some("Run inside an active Niri session with NIRI_SOCKET set".into())
                },
            });
        }
        "sway" => {
            let sock = env::var("SWAYSOCK").ok().filter(|s| !s.is_empty());
            let ok = sock
                .as_ref()
                .map(|p| UnixStream::connect(p).is_ok())
                .unwrap_or(false);
            checks.push(CheckItem {
                id: "compositor.ipc".into(),
                category: "Compositor & Wayland".into(),
                status: if ok { Status::Ok } else { Status::Fail },
                title: "Sway IPC socket".into(),
                detail: format!(
                    "WAYLAND_DISPLAY={}, SWAYSOCK={} ({})",
                    wayland.as_deref().unwrap_or("unset"),
                    sock.as_deref().unwrap_or("unset"),
                    if ok { "reachable" } else { "unreachable" }
                ),
                fix: if ok {
                    None
                } else {
                    Some("Run inside an active Sway session with SWAYSOCK set".into())
                },
            });
        }
        _ => {
            checks.push(CheckItem {
                id: "compositor.ipc".into(),
                category: "Compositor & Wayland".into(),
                status: if wayland.is_some() {
                    Status::Warn
                } else {
                    Status::Fail
                },
                title: "Wayland session".into(),
                detail: format!(
                    "WAYLAND_DISPLAY={}, no supported compositor IPC socket detected",
                    wayland.as_deref().unwrap_or("unset")
                ),
                fix: Some("Use Hyprland, Niri, or Sway for full compositor integration".into()),
            });
        }
    }

    if running.contains("hyprpaper") {
        checks.push(CheckItem {
            id: "hyprland.wallpaper".into(),
            category: "Compositor & Wayland".into(),
            status: Status::Warn,
            title: "Wallpaper backend".into(),
            detail: "hyprpaper is running in background alongside native QuickShell wallpapers, using extra RAM".into(),
            fix: Some("pkill hyprpaper  # and remove 'exec-once = hyprpaper' from hyprland.conf".into()),
        });
    } else {
        checks.push(CheckItem {
            id: "hyprland.wallpaper".into(),
            category: "Compositor & Wayland".into(),
            status: Status::Ok,
            title: "Wallpaper backend".into(),
            detail: "Native QuickShell wallpaper layer active (hyprpaper not required)".into(),
            fix: None,
        });
    }
}

fn check_audio(checks: &mut Vec<CheckItem>, running: &HashSet<String>) {
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|x| !x.is_empty())
        .unwrap_or_else(|| format!("/run/user/{}", unsafe { libc::getuid() }));
    let sock = PathBuf::from(&rt).join("pulse/native");
    let connected = UnixStream::connect(&sock).is_ok();
    let pw_pulse = running.contains("pipewire-pulse") || running.contains("pulseaudio");
    if connected {
        checks.push(CheckItem {
            id: "audio.pulse".into(),
            category: "Audio (PipeWire-Pulse)".into(),
            status: Status::Ok,
            title: "PipeWire-Pulse socket".into(),
            detail: format!(
                "Connected to {} (daemon={})",
                sock.display(),
                if pw_pulse { "running" } else { "socket-active" }
            ),
            fix: None,
        });
    } else {
        checks.push(CheckItem {
            id: "audio.pulse".into(),
            category: "Audio (PipeWire-Pulse)".into(),
            status: Status::Fail,
            title: "PipeWire-Pulse socket".into(),
            detail: format!("Cannot connect to {}", sock.display()),
            fix: Some("systemctl --user enable --now pipewire pipewire-pulse wireplumber".into()),
        });
    }
}

fn dbus_has_service(conn: &Connection, name: &str) -> (bool, bool) {
    let active = conn
        .call_method(
            Some("org.freedesktop.DBus"),
            "/org/freedesktop/DBus",
            Some("org.freedesktop.DBus"),
            "NameHasOwner",
            &(name,),
        )
        .ok()
        .and_then(|r| r.body().deserialize::<bool>().ok())
        .unwrap_or(false);
    if active {
        return (true, true);
    }
    let activatable = conn
        .call_method(
            Some("org.freedesktop.DBus"),
            "/org/freedesktop/DBus",
            Some("org.freedesktop.DBus"),
            "ListActivatableNames",
            &(),
        )
        .ok()
        .and_then(|r| r.body().deserialize::<Vec<String>>().ok())
        .map(|list| list.iter().any(|n| n == name))
        .unwrap_or(false);
    (false, activatable)
}

fn check_dbus_and_hardware(checks: &mut Vec<CheckItem>) {
    let Ok(conn) = Connection::system() else {
        checks.push(CheckItem {
            id: "dbus.system".into(),
            category: "System D-Bus & Hardware".into(),
            status: Status::Fail,
            title: "System D-Bus".into(),
            detail: "Failed to connect to system D-Bus".into(),
            fix: Some("sudo systemctl start dbus".into()),
        });
        return;
    };

    // NetworkManager
    let (nm_on, nm_act) = dbus_has_service(&conn, "org.freedesktop.NetworkManager");
    checks.push(CheckItem {
        id: "dbus.networkmanager".into(),
        category: "System D-Bus & Hardware".into(),
        status: if nm_on { Status::Ok } else { Status::Warn },
        title: "NetworkManager".into(),
        detail: if nm_on {
            "Active on System D-Bus".into()
        } else if nm_act {
            "Activatable but not running".into()
        } else {
            "Not found on System D-Bus (Wi-Fi module unavailable)".into()
        },
        fix: if nm_on {
            None
        } else {
            Some("sudo systemctl enable --now NetworkManager".into())
        },
    });

    // BlueZ
    let (bt_on, bt_act) = dbus_has_service(&conn, "org.bluez");
    checks.push(CheckItem {
        id: "dbus.bluez".into(),
        category: "System D-Bus & Hardware".into(),
        status: if bt_on { Status::Ok } else { Status::Warn },
        title: "BlueZ (Bluetooth)".into(),
        detail: if bt_on {
            "Active on System D-Bus".into()
        } else if bt_act {
            "Activatable, service not started (optional on desktop PCs)".into()
        } else {
            "Not installed (optional on desktop PCs)".into()
        },
        fix: if bt_on {
            None
        } else {
            Some("sudo systemctl enable --now bluetooth".into())
        },
    });

    // PowerProfiles
    let (pp1, pp1a) = dbus_has_service(&conn, "org.freedesktop.UPower.PowerProfiles");
    let (pp2, pp2a) = dbus_has_service(&conn, "net.hadess.PowerProfiles");
    let pp_ok = pp1 || pp2 || pp1a || pp2a;
    checks.push(CheckItem {
        id: "dbus.powerprofiles".into(),
        category: "System D-Bus & Hardware".into(),
        status: if pp_ok { Status::Ok } else { Status::Warn },
        title: "Power Profiles Daemon".into(),
        detail: if pp1 || pp2 {
            "Active on System D-Bus".into()
        } else if pp1a || pp2a {
            "Available (D-Bus activatable)".into()
        } else {
            "Not installed (power profile switching unavailable)".into()
        },
        fix: if pp_ok {
            None
        } else {
            Some("sudo pacman -S --needed power-profiles-daemon && sudo systemctl enable --now power-profiles-daemon".into())
        },
    });

    // login1 + Backlight
    let (l1, _) = dbus_has_service(&conn, "org.freedesktop.login1");
    let bl_devs: Vec<String> = fs::read_dir("/sys/class/backlight")
        .ok()
        .map(|rd| {
            rd.flatten()
                .filter_map(|e| e.file_name().into_string().ok())
                .collect()
        })
        .unwrap_or_default();
    checks.push(CheckItem {
        id: "hardware.backlight".into(),
        category: "System D-Bus & Hardware".into(),
        status: if l1 && !bl_devs.is_empty() {
            Status::Ok
        } else {
            Status::Warn
        },
        title: "Backlight & logind".into(),
        detail: if !bl_devs.is_empty() {
            format!("Devices: {} (login1={})", bl_devs.join(", "), if l1 { "ok" } else { "missing" })
        } else {
            "No /sys/class/backlight devices (normal on desktop monitors)".into()
        },
        fix: None,
    });
}

fn check_conflicts(checks: &mut Vec<CheckItem>, running: &HashSet<String>) {
    let notif_conflicts = ["dunst", "mako", "swaync", "fnott"];
    let bar_conflicts = ["waybar", "hyprpanel", "eww", "ags", "ironbar", "ashell"];

    let mut found_notif: Vec<&str> = Vec::new();
    for name in notif_conflicts {
        if running.contains(name) {
            found_notif.push(name);
        }
    }
    let mut found_bar: Vec<&str> = Vec::new();
    for name in bar_conflicts {
        if running.contains(name) {
            found_bar.push(name);
        }
    }

    if found_notif.is_empty() && found_bar.is_empty() {
        checks.push(CheckItem {
            id: "conflicts.daemons".into(),
            category: "Conflicting Daemons".into(),
            status: Status::Ok,
            title: "Bars & notification daemons".into(),
            detail: "No conflicting bars or notification daemons running".into(),
            fix: None,
        });
    } else {
        let mut all = Vec::new();
        all.extend(found_notif.iter().copied());
        all.extend(found_bar.iter().copied());
        let fix_cmd = all
            .iter()
            .map(|n| format!("pkill -x {n}"))
            .collect::<Vec<_>>()
            .join(" && ");
        checks.push(CheckItem {
            id: "conflicts.daemons".into(),
            category: "Conflicting Daemons".into(),
            status: Status::Warn,
            title: "Bars & notification daemons".into(),
            detail: format!("Running conflicts detected: {}", all.join(", ")),
            fix: Some(fix_cmd),
        });
    }
}

fn check_assets_and_tools(checks: &mut Vec<CheckItem>) {
    // Nerd Font check
    let has_nerd = run_cmd_capture("fc-list", &[":", "family"])
        .map(|(_, out, _)| {
            out.lines()
                .any(|l| l.to_lowercase().contains("nerd font"))
        })
        .unwrap_or(false);
    checks.push(CheckItem {
        id: "assets.nerdfont".into(),
        category: "Fonts, Shaders & Tools".into(),
        status: if has_nerd { Status::Ok } else { Status::Warn },
        title: "Nerd Font icons".into(),
        detail: if has_nerd {
            "Nerd Font detected via fontconfig".into()
        } else {
            "No Nerd Font found in fc-list (icons may render as boxes)".into()
        },
        fix: if has_nerd {
            None
        } else {
            Some("sudo pacman -S --needed ttf-jetbrains-mono-nerd".into())
        },
    });

    // Compiled GPU shaders check
    let mut shader_dir: Option<PathBuf> = None;
    if let Ok(exe) = env::current_exe() {
        if let Some(root) = exe.parent().and_then(|p| p.parent()) {
            let cand = root.join("shaders");
            if cand.is_dir() {
                shader_dir = Some(cand);
            }
        }
    }
    if shader_dir.is_none() {
        let cand = crate::paths::shell_root_dir().join("shaders");
        if cand.is_dir() {
            shader_dir = Some(cand);
        }
    }
    let required_shaders = [
        "theme_effects.frag.qsb",
        "audio_visualizer.frag.qsb",
        "wallpaper_transition.frag.qsb",
    ];
    let mut found_shaders = Vec::new();
    let mut missing_shaders = Vec::new();
    for s in required_shaders {
        let ok = shader_dir
            .as_ref()
            .map(|d| d.join(s).is_file())
            .unwrap_or(false);
        if ok {
            found_shaders.push(s);
        } else {
            missing_shaders.push(s);
        }
    }
    checks.push(CheckItem {
        id: "assets.shaders".into(),
        category: "Fonts, Shaders & Tools".into(),
        status: if missing_shaders.is_empty() {
            Status::Ok
        } else {
            Status::Warn
        },
        title: "Compiled GPU shaders".into(),
        detail: if missing_shaders.is_empty() {
            format!(
                "Found {} in {}",
                found_shaders.join(", "),
                shader_dir
                    .as_ref()
                    .map(|d| d.display().to_string())
                    .unwrap_or_default()
            )
        } else {
            format!("Missing {} (will use fallback)", missing_shaders.join(", "))
        },
        fix: None,
    });

    // Optional CLI helpers
    let opt_bins = ["grim", "slurp", "zenity"];
    let mut present = Vec::new();
    let mut missing = Vec::new();
    for b in opt_bins {
        if find_in_path(b).is_some() {
            present.push(b);
        } else {
            missing.push(b);
        }
    }
    checks.push(CheckItem {
        id: "tools.optional".into(),
        category: "Fonts, Shaders & Tools".into(),
        status: if missing.is_empty() {
            Status::Ok
        } else {
            Status::Warn
        },
        title: "Clipboard & screenshot helpers".into(),
        detail: if missing.is_empty() {
            format!("All present: {}", present.join(", "))
        } else {
            format!("Present: {}; missing: {}", present.join(", "), missing.join(", "))
        },
        fix: if missing.is_empty() {
            None
        } else {
            Some(format!("sudo pacman -S --needed {}", missing.join(" ")))
        },
    });

    // Optional local speech-to-text (whisper.cpp)
    let home = env::var("HOME").unwrap_or_default();
    let local_whisper = PathBuf::from(&home).join(".local/bin/whisper-cli");
    let whisper_bin = if local_whisper.is_file() {
        Some(local_whisper)
    } else {
        ["whisper-cli", "whisper-cpp", "whisper"]
            .into_iter()
            .find_map(find_in_path)
    };
    let model_dirs = [
        PathBuf::from(&home).join(".local/share/whisper"),
        PathBuf::from(&home).join(".cache/whisper"),
        PathBuf::from("/usr/share/whisper.cpp"),
    ];
    let found_model = model_dirs.iter().find_map(|d| {
        fs::read_dir(d).ok()?.flatten().find_map(|e| {
            let n = e.file_name().into_string().ok()?;
            if n.starts_with("ggml-") && n.ends_with(".bin") {
                Some(e.path())
            } else {
                None
            }
        })
    });
    let whisper_ok = whisper_bin.is_some() && found_model.is_some();
    checks.push(CheckItem {
        id: "tools.whisper_cli".into(),
        category: "Fonts, Shaders & Tools".into(),
        status: if whisper_ok { Status::Ok } else { Status::Warn },
        title: "Voice dictation (whisper.cpp, optional)".into(),
        detail: match (whisper_bin, found_model) {
            (Some(b), Some(m)) => format!("Ready: {} + {}", b.display(), m.display()),
            (Some(b), None) => format!(
                "Found {} but no ggml-*.bin model in ~/.local/share/whisper/",
                b.display()
            ),
            (None, _) => "whisper-cli not installed (optional; needed only for voice notes)".into(),
        },
        fix: if whisper_ok {
            None
        } else {
            Some("yay -S whisper.cpp && mkdir -p ~/.local/share/whisper (place ggml-base.bin there)".into())
        },
    });
}

pub fn run(args: &[String]) -> i32 {
    let mut json_mode = false;
    let mut no_color = false;
    let mut perf_mode = false;
    for a in args {
        match a.as_str() {
            "--json" => json_mode = true,
            "--no-color" => no_color = true,
            "--perf" => perf_mode = true,
            "-h" | "--help" => {
                println!("qsua doctor [--perf] [--json] [--no-color]");
                println!("  Diagnose QuickShellUA runtime environment (or live memory/perf with --perf)");
                return 0;
            }
            _ => {}
        }
    }

    if perf_mode {
        let snap = crate::perf::collect_perf_snapshot(None, 420);
        if json_mode {
            match serde_json::to_string_pretty(&snap) {
                Ok(j) => println!("{j}"),
                Err(e) => {
                    eprintln!("qsua doctor --perf: json error: {e}");
                    return 1;
                }
            }
            return 0;
        }
        let running = snap.get("running").and_then(|v| v.as_bool()).unwrap_or(false);
        println!("QuickShellUA Memory & Perf Diagnostics");
        println!("────────────────────────────────────────────────────────────");
        if !running {
            println!("  quickshell : NOT RUNNING");
            println!(
                "  qsua       : PID={} RSS={:.1} MiB PSS={:.1} MiB",
                snap["qsuaPid"],
                snap["qsuaRssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0,
                snap["qsuaPssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0
            );
            return 0;
        }
        let rss_m = snap["vmRssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let pss_m = snap["pssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let anon_m = snap["rssAnonKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let file_m = snap["rssFileKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let jsgc_m = snap["jsgcPssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let jit_m = snap["jitPssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let qsua_rss = snap["qsuaRssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        let qsua_pss = snap["qsuaPssKiB"].as_u64().unwrap_or(0) as f64 / 1024.0;
        println!(
            "  quickshell : PID={}  Threads={}  Pressure={}",
            snap["quickshellPid"], snap["threads"], snap["pressure"].as_str().unwrap_or("ok")
        );
        println!(
            "  Memory     : RSS={rss_m:.1} MiB | PSS={pss_m:.1} MiB | Anon={anon_m:.1} MiB | File={file_m:.1} MiB"
        );
        println!(
            "  Qt V4      : JSGCHeap={} reg ({jsgc_m:.2} MiB) | JITCode={} reg ({jit_m:.2} MiB)",
            snap["jsgcRegions"], snap["jitRegions"]
        );
        println!(
            "  Cgroup     : current={:.1} MiB | peak={:.1} MiB | shmem={:.1} MiB | anon={:.1} MiB",
            snap["cgroupCurrentMiB"].as_f64().unwrap_or(0.0),
            snap["cgroupPeakMiB"].as_f64().unwrap_or(0.0),
            snap["cgroupShmemMiB"].as_f64().unwrap_or(0.0),
            snap["cgroupAnonMiB"].as_f64().unwrap_or(0.0)
        );
        println!(
            "  qsua       : PID={}  RSS={qsua_rss:.1} MiB | PSS={qsua_pss:.1} MiB",
            snap["qsuaPid"]
        );
        return 0;
    }

    let is_tty = unsafe { libc::isatty(libc::STDOUT_FILENO) == 1 };
    let use_color = !no_color && is_tty && env::var("NO_COLOR").is_err();

    let resolved_paths = crate::paths::resolve();
    let layout_str = resolved_paths.layout_label();

    let running = running_comms();
    let mut checks = Vec::new();
    checks.push(CheckItem {
        id: "env.layout".into(),
        category: "Core Runtime".into(),
        status: Status::Ok,
        title: "Storage layout".into(),
        detail: format!(
            "layout: {layout_str} (config: {}, state: {})",
            resolved_paths.config_dir.display(),
            resolved_paths.state_dir.display()
        ),
        fix: None,
    });
    check_quickshell_and_qt(&mut checks);
    check_hyprland(&mut checks, &running);
    check_audio(&mut checks, &running);
    check_dbus_and_hardware(&mut checks);
    let (input_ok, input_total, input_perm_denied) = crate::keystroke::has_readable_input_events();
    if input_ok {
        checks.push(CheckItem {
            id: "hardware.input_evdev".into(),
            category: "Hardware & D-Bus".into(),
            status: Status::Ok,
            title: "Input devices (Keystroke Visualizer)".into(),
            detail: format!("Readable (/dev/input/event*, {input_total} devices)"),
            fix: None,
        });
    } else if input_perm_denied {
        checks.push(CheckItem {
            id: "hardware.input_evdev".into(),
            category: "Hardware & D-Bus".into(),
            status: Status::Warn,
            title: "Input devices (Keystroke Visualizer)".into(),
            detail: "No read permission on /dev/input/event* (optional; needed only for Keystroke Visualizer)".into(),
            fix: Some("sudo usermod -aG input $USER".into()),
        });
    }
    let (i2c_ok, i2c_total, i2c_perm_denied) = ctrl_d::ddc::check_i2c_access();
    if i2c_total == 0 {
        checks.push(CheckItem {
            id: "hardware.ddc_i2c".into(),
            category: "Hardware & D-Bus".into(),
            status: Status::Warn,
            title: "External monitor DDC/CI (/dev/i2c-*)".into(),
            detail: "No /dev/i2c-* devices found (load i2c-dev kernel module for external monitor brightness)".into(),
            fix: Some("sudo modprobe i2c-dev && echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf".into()),
        });
    } else if i2c_ok > 0 && !i2c_perm_denied {
        checks.push(CheckItem {
            id: "hardware.ddc_i2c".into(),
            category: "Hardware & D-Bus".into(),
            status: Status::Ok,
            title: "External monitor DDC/CI (/dev/i2c-*)".into(),
            detail: format!("Accessible ({i2c_ok}/{i2c_total} /dev/i2c-* buses readable/writable)"),
            fix: None,
        });
    } else {
        checks.push(CheckItem {
            id: "hardware.ddc_i2c".into(),
            category: "Hardware & D-Bus".into(),
            status: Status::Warn,
            title: "External monitor DDC/CI (/dev/i2c-*)".into(),
            detail: format!(
                "Partial/no permission on /dev/i2c-* ({i2c_ok}/{i2c_total} accessible; needs 'i2c' group for DDC/CI)"
            ),
            fix: Some("sudo modprobe i2c-dev && sudo usermod -aG i2c $USER".into()),
        });
    }
    check_conflicts(&mut checks, &running);
    check_assets_and_tools(&mut checks);

    let ok_cnt = checks.iter().filter(|c| c.status == Status::Ok).count();
    let warn_cnt = checks.iter().filter(|c| c.status == Status::Warn).count();
    let fail_cnt = checks.iter().filter(|c| c.status == Status::Fail).count();
    let report = DoctorReport {
        layout: layout_str.to_string(),
        summary: Summary {
            ok: ok_cnt,
            warn: warn_cnt,
            fail: fail_cnt,
            total: checks.len(),
        },
        checks,
    };

    if json_mode {
        match serde_json::to_string_pretty(&report) {
            Ok(j) => println!("{j}"),
            Err(e) => {
                eprintln!("qsua doctor: json error: {e}");
                return 1;
            }
        }
        return if fail_cnt > 0 { 1 } else { 0 };
    }

    let (c_bold, c_dim, c_green, c_yellow, c_red, c_cyan, c_reset) = if use_color {
        ("\x1b[1m", "\x1b[2m", "\x1b[32m", "\x1b[33m", "\x1b[31m", "\x1b[36m", "\x1b[0m")
    } else {
        ("", "", "", "", "", "", "")
    };

    println!("{c_bold}{c_cyan}QuickShellUA Environment Doctor{c_reset}");
    println!("layout: {layout_str}");
    println!("{c_dim}────────────────────────────────────────────────────────────{c_reset}");

    let mut current_cat = String::new();
    for item in &report.checks {
        if item.category != current_cat {
            current_cat = item.category.clone();
            println!("\n{c_bold}[{current_cat}]{c_reset}");
        }
        let badge = match item.status {
            Status::Ok => format!("{c_green}  OK  {c_reset}"),
            Status::Warn => format!("{c_yellow} WARN {c_reset}"),
            Status::Fail => format!("{c_red} FAIL {c_reset}"),
        };
        println!("  [{badge}] {c_bold}{}{c_reset} {c_dim}— {}{c_reset}", item.title, item.detail);
    }

    println!("\n{c_dim}────────────────────────────────────────────────────────────{c_reset}");
    println!(
        "{c_bold}Summary:{c_reset} {c_green}Passed: {ok_cnt}{c_reset} | {c_yellow}Warnings: {warn_cnt}{c_reset} | {c_red}Failed: {fail_cnt}{c_reset}"
    );

    let fixes: Vec<&CheckItem> = report
        .checks
        .iter()
        .filter(|c| c.status != Status::Ok && c.fix.is_some())
        .collect();
    if !fixes.is_empty() {
        println!("\n{c_bold}Suggested fixes:{c_reset}");
        for f in fixes {
            if let Some(ref cmd) = f.fix {
                let tag = if f.status == Status::Fail {
                    format!("{c_red}FAIL{c_reset}")
                } else {
                    format!("{c_yellow}WARN{c_reset}")
                };
                println!("  • [{tag}] {}: {c_cyan}{cmd}{c_reset}", f.title);
            }
        }
    }

    if fail_cnt > 0 { 1 } else { 0 }
}
