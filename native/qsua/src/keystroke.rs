use serde::Serialize;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::io::AsRawFd;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

const EV_KEY: u16 = 0x01;

// Linux ioctl numbers for EVIOCGBIT(ev, len)
const fn ioc(dir: u32, ty: u32, nr: u32, size: u32) -> libc::c_ulong {
    (((dir) << 30) | ((size) << 16) | ((ty) << 8) | (nr)) as libc::c_ulong
}
const IOC_READ: u32 = 2;
const fn eviocgbit(ev: u32, len: u32) -> libc::c_ulong {
    ioc(IOC_READ, b'E' as u32, 0x20 + ev, len)
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct RawInputEvent {
    tv_sec: libc::time_t,
    tv_usec: libc::suseconds_t,
    ev_type: u16,
    code: u16,
    value: i32,
}

static STOP_FLAG: AtomicBool = AtomicBool::new(false);

extern "C" fn handle_signal(_sig: libc::c_int) {
    STOP_FLAG.store(true, Ordering::Relaxed);
}

#[derive(Debug, Default, Clone)]
pub struct ModifierState {
    pub super_l: bool,
    pub super_r: bool,
    pub ctrl_l: bool,
    pub ctrl_r: bool,
    pub alt_l: bool,
    pub alt_r: bool,
    pub shift_l: bool,
    pub shift_r: bool,
}

impl ModifierState {
    pub fn update(&mut self, code: u16, pressed: bool) -> bool {
        match code {
            125 => { self.super_l = pressed; true }
            126 => { self.super_r = pressed; true }
            29 => { self.ctrl_l = pressed; true }
            97 => { self.ctrl_r = pressed; true }
            56 => { self.alt_l = pressed; true }
            100 => { self.alt_r = pressed; true }
            42 => { self.shift_l = pressed; true }
            54 => { self.shift_r = pressed; true }
            _ => false,
        }
    }

    pub fn has_super(&self) -> bool { self.super_l || self.super_r }
    pub fn has_ctrl(&self) -> bool { self.ctrl_l || self.ctrl_r }
    pub fn has_alt(&self) -> bool { self.alt_l || self.alt_r }
    pub fn has_shift(&self) -> bool { self.shift_l || self.shift_r }
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct KeystrokeEvent {
    #[serde(rename = "type")]
    pub ev_type: &'static str,
    pub combo: String,
    pub keys: Vec<String>,
    pub is_shortcut: bool,
    pub count: u32,
}

pub fn keycode_name(code: u16) -> Option<&'static str> {
    match code {
        1 => Some("Esc"),
        2 => Some("1"), 3 => Some("2"), 4 => Some("3"), 5 => Some("4"), 6 => Some("5"),
        7 => Some("6"), 8 => Some("7"), 9 => Some("8"), 10 => Some("9"), 11 => Some("0"),
        12 => Some("-"), 13 => Some("="), 14 => Some("⌫"), 15 => Some("Tab"),
        16 => Some("Q"), 17 => Some("W"), 18 => Some("E"), 19 => Some("R"), 20 => Some("T"),
        21 => Some("Y"), 22 => Some("U"), 23 => Some("I"), 24 => Some("O"), 25 => Some("P"),
        26 => Some("["), 27 => Some("]"), 28 => Some("Enter"),
        30 => Some("A"), 31 => Some("S"), 32 => Some("D"), 33 => Some("F"), 34 => Some("G"),
        35 => Some("H"), 36 => Some("J"), 37 => Some("K"), 38 => Some("L"),
        39 => Some(";"), 40 => Some("'"), 41 => Some("`"), 43 => Some("\\"),
        44 => Some("Z"), 45 => Some("X"), 46 => Some("C"), 47 => Some("V"), 48 => Some("B"),
        49 => Some("N"), 50 => Some("M"), 51 => Some(","), 52 => Some("."), 53 => Some("/"),
        57 => Some("Space"), 58 => Some("Caps"),
        59 => Some("F1"), 60 => Some("F2"), 61 => Some("F3"), 62 => Some("F4"),
        63 => Some("F5"), 64 => Some("F6"), 65 => Some("F7"), 66 => Some("F8"),
        67 => Some("F9"), 68 => Some("F10"), 87 => Some("F11"), 88 => Some("F12"),
        99 => Some("Print"),
        102 => Some("Home"), 103 => Some("↑"), 104 => Some("PgUp"),
        105 => Some("←"), 106 => Some("→"), 107 => Some("End"),
        108 => Some("↓"), 109 => Some("PgDn"), 110 => Some("Ins"), 111 => Some("Del"),
        _ => None,
    }
}

pub fn build_combo(mods: &ModifierState, code: u16) -> Option<(Vec<String>, String, bool)> {
    let key = keycode_name(code)?;
    let mut keys = Vec::with_capacity(5);
    if mods.has_super() { keys.push("Super".to_string()); }
    if mods.has_ctrl() { keys.push("Ctrl".to_string()); }
    if mods.has_alt() { keys.push("Alt".to_string()); }
    if mods.has_shift() { keys.push("Shift".to_string()); }

    let has_cmd_mod = mods.has_super() || mods.has_ctrl() || mods.has_alt();
    let is_fn_key = matches!(code, 1 | 59..=68 | 87 | 88 | 99);
    let is_shortcut = has_cmd_mod || is_fn_key;

    keys.push(key.to_string());
    let combo = keys.join(" + ");
    Some((keys, combo, is_shortcut))
}

fn bit_is_set(bytes: &[u8], bit: usize) -> bool {
    let idx = bit / 8;
    let mask = 1u8 << (bit % 8);
    bytes.get(idx).is_some_and(|b| (b & mask) != 0)
}

fn is_keyboard_evdev(fd: i32) -> bool {
    let mut ev_bits = [0u8; 4];
    let r1 = unsafe {
        libc::ioctl(fd, eviocgbit(0, ev_bits.len() as u32) as _, ev_bits.as_mut_ptr())
    };
    if r1 < 0 || !bit_is_set(&ev_bits, EV_KEY as usize) {
        return false;
    }
    let mut key_bits = [0u8; 96];
    let r2 = unsafe {
        libc::ioctl(fd, eviocgbit(EV_KEY as u32, key_bits.len() as u32) as _, key_bits.as_mut_ptr())
    };
    if r2 < 0 {
        return false;
    }
    // Real keyboard exposes A (30), Enter (28), and Space (57)
    bit_is_set(&key_bits, 30) && bit_is_set(&key_bits, 28) && bit_is_set(&key_bits, 57)
}

pub fn has_readable_input_events() -> (bool, usize, bool) {
    let Ok(rd) = fs::read_dir("/dev/input") else {
        return (false, 0, false);
    };
    let mut total_events = 0usize;
    let mut readable = 0usize;
    let mut perm_denied = false;
    for entry in rd.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if !s.starts_with("event") {
            continue;
        }
        total_events += 1;
        match OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(entry.path())
        {
            Ok(_) => readable += 1,
            Err(e) if e.kind() == io::ErrorKind::PermissionDenied => perm_denied = true,
            Err(_) => {}
        }
    }
    (readable > 0, total_events, perm_denied)
}

fn open_keyboard_devices() -> Result<Vec<File>, &'static str> {
    let Ok(rd) = fs::read_dir("/dev/input") else {
        return Err("no_input_dir");
    };
    let mut files = Vec::new();
    let mut saw_perm_denied = false;

    for entry in rd.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if !s.starts_with("event") {
            continue;
        }
        match OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(entry.path())
        {
            Ok(f) => {
                if is_keyboard_evdev(f.as_raw_fd()) {
                    files.push(f);
                }
            }
            Err(e) if e.kind() == io::ErrorKind::PermissionDenied => {
                saw_perm_denied = true;
            }
            Err(_) => {}
        }
    }

    if files.is_empty() {
        if saw_perm_denied {
            return Err("permission_denied");
        }
        return Err("no_keyboards");
    }
    Ok(files)
}

fn emit_line(s: &str) {
    let stdout = io::stdout();
    let mut lock = stdout.lock();
    let _ = writeln!(lock, "{s}");
    let _ = lock.flush();
}

pub fn run(args: &[String]) -> i32 {
    let shortcuts_only = args.iter().any(|a| a == "--shortcuts-only");

    STOP_FLAG.store(false, Ordering::Relaxed);
    unsafe {
        libc::signal(libc::SIGTERM, handle_signal as *const () as libc::sighandler_t);
        libc::signal(libc::SIGINT, handle_signal as *const () as libc::sighandler_t);
        libc::signal(libc::SIGPIPE, handle_signal as *const () as libc::sighandler_t);
    }

    let mut devices = match open_keyboard_devices() {
        Ok(d) => d,
        Err("permission_denied") => {
            emit_line(
                &serde_json::json!({
                    "type": "error",
                    "code": "permission_denied",
                    "detail": "No read access to /dev/input/event* (user not in 'input' group)",
                    "fix": "sudo usermod -aG input $USER"
                })
                .to_string(),
            );
            return 0;
        }
        Err(code) => {
            emit_line(
                &serde_json::json!({
                    "type": "error",
                    "code": code,
                    "detail": "No readable keyboard evdev device found"
                })
                .to_string(),
            );
            return 0;
        }
    };

    emit_line(
        &serde_json::json!({
            "type": "ready",
            "devices": devices.len()
        })
        .to_string(),
    );

    let mut mods = ModifierState::default();
    let mut last_combo = String::new();
    let mut last_time = Instant::now() - Duration::from_secs(10);
    let mut repeat_count: u32 = 1;
    let ev_size = std::mem::size_of::<RawInputEvent>();
    let mut raw_buf = vec![0u8; ev_size * 16];

    while !STOP_FLAG.load(Ordering::Relaxed) {
        let mut fds: Vec<libc::pollfd> = Vec::with_capacity(devices.len() + 1);
        fds.push(libc::pollfd {
            fd: libc::STDIN_FILENO,
            events: libc::POLLIN | libc::POLLHUP,
            revents: 0,
        });
        for d in &devices {
            fds.push(libc::pollfd {
                fd: d.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            });
        }

        let rc = unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, -1) };
        if rc < 0 {
            let err = io::Error::last_os_error();
            if err.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }

        // Exit immediately if parent closed stdin pipe
        if (fds[0].revents & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL)) != 0 {
            break;
        }
        if (fds[0].revents & libc::POLLIN) != 0 {
            let mut b = [0u8; 32];
            let n = unsafe { libc::read(libc::STDIN_FILENO, b.as_mut_ptr() as _, b.len()) };
            if n <= 0 {
                break;
            }
        }

        for (i, dev) in devices.iter_mut().enumerate() {
            if (fds[i + 1].revents & libc::POLLIN) == 0 {
                continue;
            }
            loop {
                match dev.read(&mut raw_buf) {
                    Ok(n) if n >= ev_size => {
                        let count = n / ev_size;
                        for k in 0..count {
                            let ev: RawInputEvent = unsafe {
                                std::ptr::read_unaligned(
                                    raw_buf.as_ptr().add(k * ev_size) as *const RawInputEvent
                                )
                            };
                            if ev.ev_type != EV_KEY {
                                continue;
                            }
                            if mods.update(ev.code, ev.value != 0) {
                                continue;
                            }
                            // Emit on key press (1) or autorepeat (2)
                            if ev.value != 1 && ev.value != 2 {
                                continue;
                            }
                            let Some((keys, combo, is_shortcut)) = build_combo(&mods, ev.code) else {
                                continue;
                            };
                            if shortcuts_only && !is_shortcut {
                                continue;
                            }
                            let now = Instant::now();
                            if combo == last_combo
                                && now.duration_since(last_time) <= Duration::from_millis(650)
                            {
                                repeat_count = repeat_count.saturating_add(1);
                            } else {
                                last_combo = combo.clone();
                                repeat_count = 1;
                            }
                            last_time = now;

                            let msg = KeystrokeEvent {
                                ev_type: "key",
                                combo,
                                keys,
                                is_shortcut,
                                count: repeat_count,
                            };
                            if let Ok(line) = serde_json::to_string(&msg) {
                                emit_line(&line);
                            }
                        }
                    }
                    Ok(_) => break,
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                    Err(_) => break,
                }
            }
        }
    }

    // All /dev/input/event* fds are closed automatically when `devices` drops here
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_super_and_ctrl_shift_combos() {
        let mut mods = ModifierState::default();
        assert!(mods.update(125, true)); // Left Super
        let (keys, combo, is_sc) = build_combo(&mods, 32).unwrap(); // D
        assert_eq!(keys, vec!["Super", "D"]);
        assert_eq!(combo, "Super + D");
        assert!(is_sc);

        assert!(mods.update(125, false));
        assert!(mods.update(29, true)); // Left Ctrl
        assert!(mods.update(42, true)); // Left Shift
        let (keys2, combo2, is_sc2) = build_combo(&mods, 31).unwrap(); // S
        assert_eq!(keys2, vec!["Ctrl", "Shift", "S"]);
        assert_eq!(combo2, "Ctrl + Shift + S");
        assert!(is_sc2);

        // Plain letter without modifiers is not a shortcut
        let mods_none = ModifierState::default();
        let (keys3, combo3, is_sc3) = build_combo(&mods_none, 30).unwrap(); // A
        assert_eq!(keys3, vec!["A"]);
        assert_eq!(combo3, "A");
        assert!(!is_sc3);
    }
}
