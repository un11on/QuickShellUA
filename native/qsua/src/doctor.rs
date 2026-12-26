//! `qsua doctor` v2 — Distro-aware, cross-PC environment diagnostics for QuickShellUA.
//!
//! Supports `--json` (schemaVersion: 2) and `--no-color`. Never hardcodes Arch-only
//! commands on Fedora/Debian/Ubuntu/openSUSE/NixOS.

use serde::Serialize;
use std::collections::HashSet;
use std::env;
use std::fs;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::Command;
use zbus::blocking::Connection;

const SCHEMA_VERSION: u32 = 2;
const QUICKSHELL_MIN_VER: (u32, u32, u32) = (0, 3, 2);

#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
#[serde(rename_all = "UPPERCASE")]
enum Status {
    Ok,
    Warn,
    Fail,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DistroFamily {
    Arch,
    Fedora,
    Debian,
    OpenSuse,
    NixOs,
    Other,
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
#[serde(rename_all = "camelCase")]
struct DoctorReport {
    schema_version: u32,
    distro: String,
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

fn detect_distro() -> (DistroFamily, String) {
    let raw = fs::read_to_string("/etc/os-release").unwrap_or_default();
    let mut id = String::new();
    let mut id_like = String::new();
    let mut pretty = String::new();
    for line in raw.lines() {
        if let Some(v) = line.strip_prefix("ID=") {
            id = v.trim_matches('"').to_ascii_lowercase();
        } else if let Some(v) = line.strip_prefix("ID_LIKE=") {
            id_like = v.trim_matches('"').to_ascii_lowercase();
        } else if let Some(v) = line.strip_prefix("PRETTY_NAME=") {
            pretty = v.trim_matches('"').to_string();
        }
    }
    let hay = format!("{id} {id_like}");
    let fam = if id == "nixos" || hay.contains("nixos") {
        DistroFamily::NixOs
    } else if matches!(id.as_str(), "arch" | "cachyos" | "endeavouros" | "manjaro" | "garuda")
        || hay.contains("arch")
    {
        DistroFamily::Arch
    } else if matches!(id.as_str(), "fedora" | "nobara" | "bazzite" | "rhel")
        || hay.contains("fedora")
    {
        DistroFamily::Fedora
    } else if matches!(id.as_str(), "debian" | "ubuntu" | "pop" | "linuxmint" | "kali")
        || hay.contains("debian")
        || hay.contains("ubuntu")
    {
        DistroFamily::Debian
    } else if id.contains("suse") || hay.contains("suse") {
        DistroFamily::OpenSuse
    } else {
        DistroFamily::Other
    };
    let label = if !pretty.is_empty() {
        pretty
    } else if !id.is_empty() {
        id
    } else {
        "Linux".to_string()
    };
    (fam, label)
}

fn pkg_install_hint(fam: DistroFamily, pkg_arch: &str, pkg_fedora: &str, pkg_deb: &str, pkg_suse: &str) -> String {
    match fam {
        DistroFamily::Arch => {
            let helper = if find_in_path("paru").is_some() {
                "paru"
            } else if find_in_path("yay").is_some() {
                "yay"
            } else {
                "sudo pacman"
            };
            format!("{helper} -S --needed {pkg_arch}")
        }
        DistroFamily::Fedora => format!("sudo dnf install -y {pkg_fedora}"),
        DistroFamily::Debian => format!("sudo apt install -y {pkg_deb}"),
        DistroFamily::OpenSuse => format!("sudo zypper install -y {pkg_suse}"),
        DistroFamily::NixOs => format!("Add {pkg_arch} to environment.systemPackages / home.packages in your Nix config"),
        DistroFamily::Other => format!("Install package: {pkg_arch}"),
    }
}

fn quickshell_install_hint(fam: DistroFamily) -> String {
    match fam {
        DistroFamily::Arch => {
            let helper = if find_in_path("paru").is_some() {
                "paru"
            } else if find_in_path("yay").is_some() {
                "yay"
            } else {
                "paru"
            };
            format!("{helper} -S --needed quickshell")
        }
        DistroFamily::Fedora => "sudo dnf copr enable errornointernet/quickshell && sudo dnf install -y quickshell".to_string(),
        DistroFamily::Debian => "Build quickshell >= 0.3.2 from source (https://quickshell.outfoxxed.me/docs/install)".to_string(),
        DistroFamily::OpenSuse => "sudo zypper install -y quickshell (or build >= 0.3.2 from source)".to_string(),
        DistroFamily::NixOs => "Use inputs.quickshell.packages.${system}.default (>= 0.3.2) in your flake".to_string(),
        DistroFamily::Other => "Install or upgrade quickshell >= 0.3.2".to_string(),
    }
}

fn parse_semver(text: &str) -> Option<(u32, u32, u32)> {
    for tok in text.split(|c: char| !c.is_ascii_digit() && c != '.') {
        let parts: Vec<&str> = tok.split('.').filter(|s| !s.is_empty()).collect();
        if parts.len() >= 3 {
            if let (Ok(a), Ok(b), Ok(c)) = (
                parts[0].parse::<u32>(),
                parts[1].parse::<u32>(),
                parts[2].parse::<u32>(),
            ) {
                return Some((a, b, c));
            }
        }
    }
    None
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

fn check_quickshell_and_qt(fam: DistroFamily, checks: &mut Vec<CheckItem>) {
    let Some(qs_path) = find_in_path("quickshell").or_else(|| find_in_path("qs")) else {
        checks.push(CheckItem {
            id: "quickshell.bin".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Fail,
            title: "QuickShell binary".into(),
            detail: "quickshell not found in PATH".into(),
            fix: Some(quickshell_install_hint(fam)),
        });
        return;
    };

    let qs_str = qs_path.to_string_lossy().to_string();
    let (ver_code, ver_out, ver_err) =
        run_cmd_capture(&qs_str, &["--version"]).unwrap_or((-1, String::new(), String::new()));
    let combined = format!("{ver_out}\n{ver_err}");
    let first_ver = ver_out
        .lines()
        .find(|l| !l.trim().is_empty())
        .unwrap_or("unknown")
        .trim()
        .to_string();

    if ver_code != 0 {
        checks.push(CheckItem {
            id: "quickshell.bin".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Fail,
            title: "QuickShell binary".into(),
            detail: format!("failed to run --version (exit {ver_code})"),
            fix: Some(quickshell_install_hint(fam)),
        });
    } else if let Some(v) = parse_semver(&first_ver) {
        if v >= QUICKSHELL_MIN_VER {
            checks.push(CheckItem {
                id: "quickshell.bin".into(),
                category: "QuickShell & Qt6".into(),
                status: Status::Ok,
                title: "QuickShell version".into(),
                detail: format!("{first_ver} (>= 0.3.2, {qs_str})"),
                fix: None,
            });
        } else {
            checks.push(CheckItem {
                id: "quickshell.bin".into(),
                category: "QuickShell & Qt6".into(),
                status: Status::Fail,
                title: "QuickShell version".into(),
                detail: format!(
                    "{first_ver} is older than required 0.3.2 (needed for Polkit, UPower, GlobalShortcut, Socket)"
                ),
                fix: Some(quickshell_install_hint(fam)),
            });
        }
    } else {
        checks.push(CheckItem {
            id: "quickshell.bin".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Warn,
            title: "QuickShell version".into(),
            detail: format!("{first_ver} (unable to parse semver; >= 0.3.2 required)"),
            fix: None,
        });
    }

    // Qt6 ABI mismatch warning
    if combined.contains("built against Qt") && combined.contains("updated to Qt") {
        checks.push(CheckItem {
            id: "quickshell.abi".into(),
            category: "QuickShell & Qt6".into(),
            status: Status::Warn,
            title: "Qt6 ABI compatibility".into(),
            detail: "Quickshell was built against a different Qt6 minor version".into(),
            fix: Some(quickshell_install_hint(fam)),
        });
    }

    // ldd check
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
                detail: format!("Missing libraries: {}", missing.join(", ")),
                fix: Some(quickshell_install_hint(fam)),
            });
        }
    }

    // Qt6 QML import directories check
    let qml_roots = [
        "/usr/lib/qt6/qml",
        "/usr/lib64/qt6/qml",
        "/usr/lib/x86_64-linux-gnu/qt6/qml",
        "/usr/lib/aarch64-linux-gnu/qt6/qml",
    ];
    let has_qt_qml = qml_roots.iter().any(|r| Path::new(r).is_dir());
    let has_qt_effects = qml_roots
        .iter()
        .any(|r| Path::new(r).join("QtQuick/Effects").is_dir());
    checks.push(CheckItem {
        id: "qt6.qml_modules".into(),
        category: "QuickShell & Qt6".into(),
        status: if has_qt_qml && has_qt_effects {
            Status::Ok
        } else {
            Status::Warn
        },
        title: "Qt6 QML modules".into(),
        detail: if has_qt_qml && has_qt_effects {
            "QtQuick & QtQuick.Effects modules present".into()
        } else {
            "Standard Qt6 QML paths not found (ignore on NixOS)".into()
        },
        fix: if has_qt_qml && has_qt_effects {
            None
        } else {
            Some(pkg_install_hint(
                fam,
                "qt6-declarative qt6-5compat qt6-svg qt6-shadertools",
                "qt6-qtdeclarative qt6-qt5compat qt6-qtsvg qt6-qtshadertools",
                "qml6-module-qtquick-effects qt6-svg-plugins",
                "qt6-declarative-imports qt6-shadertools",
            ))
        },
    });
}

fn check_hyprland(fam: DistroFamily, checks: &mut Vec<CheckItem>) {
    let sig = env::var("HYPRLAND_INSTANCE_SIGNATURE").unwrap_or_default();
    let rt = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| {
        let uid = unsafe { libc::getuid() };
        format!("/run/user/{uid}")
    });
    let sock = PathBuf::from(&rt)
        .join("hypr")
        .join(&sig)
        .join(".socket.sock");

    if sig.is_empty() || !sock.exists() {
        checks.push(CheckItem {
            id: "hyprland.ipc".into(),
            category: "Hyprland".into(),
            status: Status::Warn,
            title: "Hyprland IPC socket".into(),
            detail: "HYPRLAND_INSTANCE_SIGNATURE not set or socket missing (outside Hyprland session?)".into(),
            fix: None,
        });
        return;
    }

    let ver_info = run_cmd_capture("hyprctl", &["version"]).map(|(_, o, _)| o);
    let ver_line = ver_info
        .as_deref()
        .and_then(|s| s.lines().next())
        .unwrap_or("Hyprland active")
        .trim()
        .to_string();
    let is_lua = parse_semver(&ver_line)
        .map(|v| v >= (0, 57, 0))
        .unwrap_or(false);
    checks.push(CheckItem {
        id: "hyprland.ipc".into(),
        category: "Hyprland".into(),
        status: Status::Ok,
        title: "Hyprland IPC".into(),
        detail: format!(
            "{ver_line} ({})",
            if is_lua { "Lua 0.57+ config" } else { "legacy/compat" }
        ),
        fix: None,
    });

    // Check ecosystem:enforce_permissions (breaks screencopy if enabled without hl.permission)
    if let Some((0, out, _)) = run_cmd_capture("hyprctl", &["getoption", "ecosystem:enforce_permissions", "-j"]) {
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(&out) {
            let enforced = v.get("int").and_then(|n| n.as_i64()).unwrap_or(0) != 0;
            if enforced {
                checks.push(CheckItem {
                    id: "hyprland.permissions".into(),
                    category: "Hyprland".into(),
                    status: Status::Warn,
                    title: "Hyprland enforce_permissions".into(),
                    detail: "ecosystem:enforce_permissions is enabled; screencopy (Shot Studio / Switcher / Overview) requires explicit permission".into(),
                    fix: Some(r#"Add to hyprland.lua: hl.permission({ target = "/usr/bin/quickshell", permission = "screencopy", mode = "allow" })"#.into()),
                });
            }
        }
    }

    let _ = fam;
}

fn check_dbus_services(fam: DistroFamily, checks: &mut Vec<CheckItem>) {
    let sys_conn = Connection::system().ok();
    let list_names = |conn: &Connection| -> HashSet<String> {
        let mut set = HashSet::new();
        if let Ok(rep) = conn.call_method(
            Some("org.freedesktop.DBus"),
            "/org/freedesktop/DBus",
            Some("org.freedesktop.DBus"),
            "ListNames",
            &(),
        ) {
            if let Ok(names) = rep.body().deserialize::<Vec<String>>() {
                for n in names {
                    set.insert(n);
                }
            }
        }
        set
    };

    let sys_names = sys_conn.as_ref().map(list_names).unwrap_or_default();
    let services = [
        ("dbus.login1", "org.freedesktop.login1", "systemd-logind", true, "systemd", "systemd", "systemd", "systemd"),
        ("dbus.upower", "org.freedesktop.UPower", "UPower (battery)", false, "upower", "upower", "upower", "upower"),
        ("dbus.nm", "org.freedesktop.NetworkManager", "NetworkManager (Wi-Fi)", false, "networkmanager", "NetworkManager", "network-manager", "NetworkManager"),
        ("dbus.bluez", "org.bluez", "BlueZ (Bluetooth)", false, "bluez", "bluez", "bluez", "bluez"),
    ];

    for (id, bus, title, required, pa, pf, pd, ps) in services {
        let active = sys_names.contains(bus);
        checks.push(CheckItem {
            id: id.into(),
            category: "D-Bus Services".into(),
            status: if active {
                Status::Ok
            } else if required {
                Status::Fail
            } else {
                Status::Warn
            },
            title: title.into(),
            detail: if active {
                format!("{bus} active on system bus")
            } else {
                format!("{bus} not active (optional on desktops without this hardware)")
            },
            fix: if active {
                None
            } else {
                Some(pkg_install_hint(fam, pa, pf, pd, ps))
            },
        });
    }
}

fn check_brightness_hardware(fam: DistroFamily, checks: &mut Vec<CheckItem>) {
    let bl_devs: Vec<String> = fs::read_dir("/sys/class/backlight")
        .ok()
        .map(|rd| {
            rd.flatten()
                .filter_map(|e| e.file_name().into_string().ok())
                .collect()
        })
        .unwrap_or_default();

    if !bl_devs.is_empty() {
        checks.push(CheckItem {
            id: "hw.brightness".into(),
            category: "Hardware".into(),
            status: Status::Ok,
            title: "Display brightness".into(),
            detail: format!("Internal backlight device(s): {}", bl_devs.join(", ")),
            fix: None,
        });
        return;
    }

    // No internal backlight (desktop PC): check DDC/CI /dev/i2c-*
    let i2c_devs: Vec<PathBuf> = fs::read_dir("/dev")
        .ok()
        .map(|rd| {
            rd.flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.file_name()
                        .and_then(|s| s.to_str())
                        .map(|n| n.starts_with("i2c-"))
                        .unwrap_or(false)
                })
                .collect()
        })
        .unwrap_or_default();

    if i2c_devs.is_empty() {
        checks.push(CheckItem {
            id: "hw.brightness".into(),
            category: "Hardware".into(),
            status: Status::Ok,
            title: "Display brightness".into(),
            detail: "Desktop PC without internal backlight (load i2c-dev for optional external DDC/CI)".into(),
            fix: None,
        });
        return;
    }

    let any_rw = i2c_devs
        .iter()
        .any(|p| fs::OpenOptions::new().read(true).write(true).open(p).is_ok());
    if any_rw {
        checks.push(CheckItem {
            id: "hw.brightness".into(),
            category: "Hardware".into(),
            status: Status::Ok,
            title: "Display brightness (DDC/CI)".into(),
            detail: format!("External DDC/CI buses accessible ({} /dev/i2c-* nodes)", i2c_devs.len()),
            fix: None,
        });
    } else {
        checks.push(CheckItem {
            id: "hw.brightness".into(),
            category: "Hardware".into(),
            status: Status::Warn,
            title: "Display brightness (DDC/CI)".into(),
            detail: format!("{} /dev/i2c-* nodes exist, but current user lacks rw permissions", i2c_devs.len()),
            fix: Some("sudo usermod -aG i2c $USER && newgrp i2c".into()),
        });
    }
    let _ = fam;
}

fn check_runtime_and_conflicts(fam: DistroFamily, checks: &mut Vec<CheckItem>) {
    // 1. Daemon socket
    let rt = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| {
        let uid = unsafe { libc::getuid() };
        format!("/run/user/{uid}")
    });
    let sock = PathBuf::from(&rt).join("qsua").join("daemon.sock");
    let sock_ok = sock.exists() && UnixStream::connect(&sock).is_ok();
    checks.push(CheckItem {
        id: "qsua.daemon".into(),
        category: "QuickShellUA Runtime".into(),
        status: if sock_ok { Status::Ok } else { Status::Warn },
        title: "Unified qsua daemon socket".into(),
        detail: if sock_ok {
            format!("Connected to {}", sock.display())
        } else {
            format!("{} not listening (starts automatically with QuickShellUA)", sock.display())
        },
        fix: None,
    });

    // 2. systemd --user quickshellua.service
    let home = env::var("HOME").unwrap_or_default();
    let unit_path = PathBuf::from(&home).join(".config/systemd/user/quickshellua.service");
    if unit_path.is_file() {
        let active = run_cmd_capture("systemctl", &["--user", "is-active", "quickshellua.service"])
            .map(|(c, _, _)| c == 0)
            .unwrap_or(false);
        checks.push(CheckItem {
            id: "qsua.systemd".into(),
            category: "QuickShellUA Runtime".into(),
            status: if active { Status::Ok } else { Status::Warn },
            title: "systemd user unit (quickshellua.service)".into(),
            detail: if active {
                "quickshellua.service is active".into()
            } else {
                "quickshellua.service installed but inactive".into()
            },
            fix: if active {
                None
            } else {
                Some("systemctl --user enable --now quickshellua.service".into())
            },
        });
    }

    // 3. Conflicting daemons
    let comms = running_comms();
    let conflict_list = [
        "dunst",
        "mako",
        "swaync",
        "fnott",
        "waybar",
        "ags",
        "hyprpanel",
        "hyprpolkitagent",
        "polkit-kde-agent-1",
        "polkit-gnome-authentication-agent-1",
        "hypridle",
        "hyprsunset",
        "awww-daemon",
        "hyprpaper",
        "swayosd-server",
        "wl-paste",
        "cliphist",
    ];
    let found: Vec<&str> = conflict_list
        .iter()
        .copied()
        .filter(|name| comms.contains(*name))
        .collect();
    if found.is_empty() {
        checks.push(CheckItem {
            id: "runtime.conflicts".into(),
            category: "QuickShellUA Runtime".into(),
            status: Status::Ok,
            title: "Conflicting daemons".into(),
            detail: "No conflicting bar/notification/polkit/wallpaper/clipboard daemons running".into(),
            fix: None,
        });
    } else {
        checks.push(CheckItem {
            id: "runtime.conflicts".into(),
            category: "QuickShellUA Runtime".into(),
            status: Status::Warn,
            title: "Conflicting daemons".into(),
            detail: format!("Running alongside QuickShellUA: {}", found.join(", ")),
            fix: Some(format!("Stop/disable conflicting services: pkill -x {}", found[0])),
        });
    }

    // 4. Nerd Font
    let has_nf = run_cmd_capture("fc-list", &[":", "family"])
        .map(|(_, o, _)| o.to_ascii_lowercase().contains("nerd font"))
        .unwrap_or(false);
    checks.push(CheckItem {
        id: "fonts.nerd".into(),
        category: "Fonts".into(),
        status: if has_nf { Status::Ok } else { Status::Warn },
        title: "Nerd Font icons".into(),
        detail: if has_nf {
            "Nerd Font detected in fontconfig".into()
        } else {
            "No Nerd Font found (icons in TopBar / Control Center may show boxes)".into()
        },
        fix: if has_nf {
            None
        } else {
            Some(pkg_install_hint(
                fam,
                "ttf-jetbrains-mono-nerd",
                "jetbrains-mono-fonts-all",
                "fonts-jetbrains-mono",
                "jetbrains-mono-fonts",
            ))
        },
    });
}

pub fn run(args: &[String]) -> i32 {
    let as_json = args.iter().any(|a| a == "--json");
    let no_color = args.iter().any(|a| a == "--no-color") || env::var("NO_COLOR").is_ok();

    let (fam, distro_name) = detect_distro();
    let mut checks = Vec::new();
    check_quickshell_and_qt(fam, &mut checks);
    check_hyprland(fam, &mut checks);
    check_dbus_services(fam, &mut checks);
    check_brightness_hardware(fam, &mut checks);
    check_runtime_and_conflicts(fam, &mut checks);

    let ok = checks.iter().filter(|c| c.status == Status::Ok).count();
    let warn = checks.iter().filter(|c| c.status == Status::Warn).count();
    let fail = checks.iter().filter(|c| c.status == Status::Fail).count();
    let report = DoctorReport {
        schema_version: SCHEMA_VERSION,
        distro: distro_name,
        summary: Summary {
            ok,
            warn,
            fail,
            total: checks.len(),
        },
        checks,
    };

    if as_json {
        println!(
            "{}",
            serde_json::to_string_pretty(&report).unwrap_or_else(|_| "{}".into())
        );
    } else {
        let (grn, yel, red, dim, rst) = if no_color {
            ("", "", "", "", "")
        } else {
            ("\x1b[32m", "\x1b[33m", "\x1b[31m", "\x1b[2m", "\x1b[0m")
        };
        println!("QuickShellUA Doctor v2 — {} ({} checks)", report.distro, report.summary.total);
        for c in &report.checks {
            let tag = match c.status {
                Status::Ok => format!("{grn}[ OK ]{rst}"),
                Status::Warn => format!("{yel}[WARN]{rst}"),
                Status::Fail => format!("{red}[FAIL]{rst}"),
            };
            println!("  {tag} {}: {}", c.title, c.detail);
            if let Some(ref f) = c.fix {
                println!("         {dim}fix: {f}{rst}");
            }
        }
        println!(
            "Summary: {grn}{ok} ok{rst}, {yel}{warn} warn{rst}, {red}{fail} fail{rst}"
        );
    }

    if fail > 0 { 1 } else { 0 }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_semver_variants() {
        assert_eq!(parse_semver("quickshell 0.3.2, revision abc"), Some((0, 3, 2)));
        assert_eq!(parse_semver("Hyprland 0.57.2 built from branch"), Some((0, 57, 2)));
        assert!(parse_semver("0.3.1").unwrap() < QUICKSHELL_MIN_VER);
        assert!(parse_semver("0.3.2").unwrap() >= QUICKSHELL_MIN_VER);
    }

    #[test]
    fn distro_install_hints_never_use_paru_on_fedora_or_debian() {
        let fed = quickshell_install_hint(DistroFamily::Fedora);
        assert!(!fed.contains("paru") && fed.contains("dnf"));
        let deb = pkg_install_hint(DistroFamily::Debian, "upower", "upower", "upower", "upower");
        assert!(!deb.contains("paru") && deb.contains("apt"));
    }
}
