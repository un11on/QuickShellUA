use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use zbus::blocking::Connection;

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct BrightnessState {
    pub available: bool,
    pub device: String,
    pub devices: Vec<String>,
    pub raw: u32,
    pub max: u32,
    pub value: f64,
    pub percent: u32,
}

impl Default for BrightnessState {
    fn default() -> Self {
        Self {
            available: false,
            device: String::new(),
            devices: Vec::new(),
            raw: 0,
            max: 1,
            value: 0.0,
            percent: 0,
        }
    }
}

pub fn discover_devices() -> (String, Vec<String>) {
    let base = Path::new("/sys/class/backlight");
    let Ok(rd) = fs::read_dir(base) else {
        return (String::new(), Vec::new());
    };
    let mut all: Vec<String> = rd
        .flatten()
        .filter_map(|e| e.file_name().into_string().ok())
        .collect();
    all.sort();
    if all.is_empty() {
        return (String::new(), all);
    }
    // Prefer internal laptop panel (eDP) like BrightnessService.qml
    for name in &all {
        if let Ok(target) = fs::canonicalize(base.join(name)) {
            if target.to_string_lossy().contains("eDP") {
                return (name.clone(), all);
            }
        }
    }
    // Otherwise prefer kernel `raw` backlight drivers (Intel/AMD/NVIDIA) over firmware/platform
    for name in &all {
        if let Ok(kind) = fs::read_to_string(base.join(name).join("type")) {
            if kind.trim().eq_ignore_ascii_case("raw") {
                return (name.clone(), all);
            }
        }
    }
    (all[0].clone(), all)
}

fn read_u32(path: &Path) -> Option<u32> {
    fs::read_to_string(path).ok()?.trim().parse::<u32>().ok()
}

pub fn read_state(preferred: Option<&str>) -> BrightnessState {
    let (default_dev, devices) = discover_devices();
    let device = preferred
        .filter(|d| !d.is_empty() && devices.iter().any(|x| x == d))
        .map(str::to_string)
        .unwrap_or(default_dev);
    if device.is_empty() {
        return BrightnessState::default();
    }
    let dir = PathBuf::from("/sys/class/backlight").join(&device);
    let max = read_u32(&dir.join("max_brightness")).unwrap_or(0);
    let raw = read_u32(&dir.join("actual_brightness"))
        .or_else(|| read_u32(&dir.join("brightness")))
        .unwrap_or(0);
    if max == 0 {
        return BrightnessState {
            available: false,
            device,
            devices,
            raw: 0,
            max: 1,
            value: 0.0,
            percent: 0,
        };
    }
    let val = (raw as f64 / max as f64).clamp(0.0, 1.0);
    let pct = (val * 100.0).round().clamp(0.0, 100.0) as u32;
    BrightnessState {
        available: true,
        device,
        devices,
        raw,
        max,
        value: (val * 10000.0).round() / 10000.0,
        percent: pct,
    }
}

pub fn set_brightness(
    conn: Option<&Connection>,
    device: Option<&str>,
    percent: Option<f64>,
    value: Option<f64>,
    delta: Option<f64>,
) -> Result<BrightnessState, String> {
    let cur = read_state(device);
    if !cur.available || cur.device.is_empty() || cur.max == 0 {
        return Err("no backlight device available".to_string());
    }
    let target_frac = if let Some(v) = value {
        v.clamp(0.01, 1.0)
    } else if let Some(p) = percent {
        (p / 100.0).clamp(0.01, 1.0)
    } else if let Some(d) = delta {
        (cur.value + d).clamp(0.01, 1.0)
    } else {
        return Err("missing percent, value, or delta".to_string());
    };

    let raw = ((target_frac * cur.max as f64).round() as u32).clamp(1, cur.max);

    // 1. Preferred: systemd-logind SetBrightness (works without video group)
    let mut ok = false;
    let mut logind_err: Option<String> = None;
    if let Some(c) = conn {
        // Try /session/auto first, then explicit XDG_SESSION_ID if running inside user@.service
        let mut session_paths: Vec<String> = vec!["/org/freedesktop/login1/session/auto".to_string()];
        if let Ok(sid) = std::env::var("XDG_SESSION_ID") {
            let sid = sid.trim();
            if !sid.is_empty() {
                if let Ok(reply) = c.call_method(
                    Some("org.freedesktop.login1"),
                    "/org/freedesktop/login1",
                    Some("org.freedesktop.login1.Manager"),
                    "GetSession",
                    &(sid,),
                ) {
                    if let Ok(path) = reply.body().deserialize::<zbus::zvariant::OwnedObjectPath>() {
                        session_paths.push(path.as_str().to_string());
                    }
                }
            }
        }
        for sp in session_paths {
            match c.call_method(
                Some("org.freedesktop.login1"),
                sp.as_str(),
                Some("org.freedesktop.login1.Session"),
                "SetBrightness",
                &("backlight", cur.device.as_str(), raw),
            ) {
                Ok(_) => {
                    ok = true;
                    break;
                }
                Err(e) => {
                    logind_err = Some(format!("{sp}: {e}"));
                }
            }
        }
    }

    // 2. Fallback: direct sysfs write (works when user is in `video` group or udev rule grants access)
    if !ok {
        let path = PathBuf::from("/sys/class/backlight")
            .join(&cur.device)
            .join("brightness");
        if let Err(e) = fs::write(&path, format!("{raw}\n")) {
            let msg = format!(
                "failed to set brightness on {} (raw={raw}): sysfs={e}, logind={}",
                cur.device,
                logind_err.as_deref().unwrap_or("unavailable")
            );
            eprintln!("ctrl-d brightness: {msg}");
            return Err(msg);
        }
    }

    Ok(read_state(Some(&cur.device)))
}

/// Blocks on Linux inotify watching brightness files (0% CPU while idle).
pub fn watch_loop<F>(mut on_change: F)
where
    F: FnMut(BrightnessState),
{
    let initial = read_state(None);
    if !initial.available || initial.device.is_empty() {
        return;
    }

    let fd = unsafe { libc::inotify_init1(libc::IN_CLOEXEC) };
    if fd < 0 {
        return;
    }

    let dir = PathBuf::from("/sys/class/backlight").join(&initial.device);
    let mut watched = 0;
    for fname in ["brightness", "actual_brightness"] {
        let p = dir.join(fname);
        if let Ok(cstr) = std::ffi::CString::new(p.to_string_lossy().as_bytes()) {
            let wd = unsafe {
                libc::inotify_add_watch(
                    fd,
                    cstr.as_ptr(),
                    libc::IN_MODIFY | libc::IN_CLOSE_WRITE | libc::IN_ATTRIB,
                )
            };
            if wd >= 0 {
                watched += 1;
            }
        }
    }
    if watched == 0 {
        unsafe { libc::close(fd) };
        return;
    }

    let mut last = initial;
    let mut buf = [0u8; 4096];
    loop {
        let n = unsafe { libc::read(fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
        if n <= 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
        // Small coalesce delay so rapid key-repeat / hardware step settles cleanly
        std::thread::sleep(std::time::Duration::from_millis(25));
        let cur = read_state(Some(&last.device));
        if cur != last {
            last = cur.clone();
            on_change(cur);
        }
    }

    unsafe { libc::close(fd) };
}
