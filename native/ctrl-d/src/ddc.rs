//! Native DDC/CI external monitor brightness & contrast control over `/dev/i2c-*`.
//!
//! Uses Linux `I2C_SLAVE` (`0x0703`) ioctl to address `0x37` (DDC/CI) with VCP codes
//! `0x10` (Luminance / Brightness) and `0x12` (Contrast).
//! - Maps `/sys/class/drm/card*-*/ddc` -> connector names (`DP-3`, `HDMI-A-1`, etc.)
//!   and strictly excludes internal `eDP-*` panels.
//! - Uses a single coalescing background writer (`Condvar`, 0.0% idle CPU, ~60ms debounce,
//!   >=50ms inter-packet pacing) so rapid slider drags never queue up stale I2C packets.
//! - Gracefully falls back when `/dev/i2c-*` permissions are absent (`needs_i2c_group`).

use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::io::AsRawFd;
use std::path::Path;
use std::sync::{Arc, Condvar, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant};

const I2C_SLAVE: libc::Ioctl = 0x0703;
const DDC_ADDR: libc::c_ulong = 0x37;
pub const VCP_BRIGHTNESS: u8 = 0x10;
pub const VCP_CONTRAST: u8 = 0x12;

static DDC_LOCK: OnceLock<Mutex<Option<Instant>>> = OnceLock::new();
static DDC_CACHE: OnceLock<Mutex<DdcListResult>> = OnceLock::new();
static DDC_WRITER: OnceLock<DdcWriteWorker> = OnceLock::new();

fn pace_ddc() -> std::sync::MutexGuard<'static, Option<Instant>> {
    let mtx = DDC_LOCK.get_or_init(|| Mutex::new(None));
    let mut guard = mtx.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(last) = *guard {
        let elapsed = last.elapsed();
        let min_gap = Duration::from_millis(50);
        if elapsed < min_gap {
            thread::sleep(min_gap - elapsed);
        }
    }
    *guard = Some(Instant::now());
    guard
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DdcDisplay {
    pub id: String,
    pub bus: u32,
    pub connector: String,
    pub name: String,
    pub brightness: u16,
    pub max_brightness: u16,
    pub percent: u32,
    pub contrast: Option<u16>,
    pub max_contrast: Option<u16>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DdcListResult {
    pub displays: Vec<DdcDisplay>,
    pub status: &'static str, // "ok" | "needs_i2c_group" | "no_displays"
    #[serde(skip_serializing_if = "Option::is_none")]
    pub permission_hint: Option<String>,
}

impl Default for DdcListResult {
    fn default() -> Self {
        Self {
            displays: Vec::new(),
            status: "no_displays",
            permission_hint: None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VcpValue {
    pub current: u16,
    pub max: u16,
}

/// Build a 5-byte DDC/CI Get VCP Feature packet with XOR checksum (`0x6E ^ ...`).
pub fn build_get_vcp_packet(vcp: u8) -> [u8; 5] {
    let chk = 0x6Eu8 ^ 0x51 ^ 0x82 ^ 0x01 ^ vcp;
    [0x51u8, 0x82, 0x01, vcp, chk]
}

/// Build a 7-byte DDC/CI Set VCP Feature packet with XOR checksum (`0x6E ^ ...`).
pub fn build_set_vcp_packet(vcp: u8, value: u16) -> [u8; 7] {
    let hi = ((value >> 8) & 0xFF) as u8;
    let lo = (value & 0xFF) as u8;
    let chk = 0x6Eu8 ^ 0x51 ^ 0x84 ^ 0x03 ^ vcp ^ hi ^ lo;
    [0x51u8, 0x84, 0x03, vcp, hi, lo, chk]
}

/// Parse a 12-byte DDC/CI Get VCP Feature Reply packet.
/// Layout: `[0x6E, 0x88, 0x02, rc, vcp, type, mh, ml, sh, sl, checksum, ...]`
/// Checksum is XOR of `0x50` (host read addr) and bytes `0..10`.
pub fn parse_vcp_reply(buf: &[u8], expected_vcp: u8) -> Result<VcpValue, String> {
    if buf.len() < 11 {
        return Err("DDC reply too short".to_string());
    }
    if buf[0] != 0x6E {
        return Err(format!("unexpected DDC source 0x{:02X}", buf[0]));
    }
    let len = (buf[1] & 0x7F) as usize;
    if len < 8 || 2 + len >= buf.len() {
        return Err(format!("invalid DDC reply length {len}"));
    }
    if buf[2] != 0x02 {
        return Err(format!("unexpected DDC opcode 0x{:02X}", buf[2]));
    }
    if buf[3] != 0x00 {
        return Err(format!("DDC VCP unsupported/error rc=0x{:02X}", buf[3]));
    }
    if buf[4] != expected_vcp {
        return Err(format!(
            "DDC VCP mismatch: got 0x{:02X}, expected 0x{:02X}",
            buf[4], expected_vcp
        ));
    }
    let mut chk: u8 = 0x50;
    for &b in &buf[0..10] {
        chk ^= b;
    }
    if chk != buf[10] {
        return Err(format!(
            "DDC checksum mismatch: calc 0x{:02X} != 0x{:02X}",
            chk, buf[10]
        ));
    }
    let max = u16::from_be_bytes([buf[6], buf[7]]);
    let current = u16::from_be_bytes([buf[8], buf[9]]);
    if max == 0 {
        return Err("DDC VCP max is 0".to_string());
    }
    Ok(VcpValue { current, max })
}

/// Extract connector name (e.g. `card1-DP-3` -> `DP-3`, `card0-eDP-1` -> `eDP-1`).
pub fn parse_drm_connector_name(dir_name: &str) -> Option<String> {
    let rest = dir_name.strip_prefix("card")?;
    let dash = rest.find('-')?;
    let conn = &rest[dash + 1..];
    if conn.is_empty() {
        return None;
    }
    Some(conn.to_string())
}

pub fn is_internal_edp_connector(connector: &str) -> bool {
    let lo = connector.to_ascii_lowercase();
    lo.starts_with("edp") || lo.starts_with("lvds") || lo.starts_with("dsi")
}

/// Map `/dev/i2c-<bus>` -> DRM connector name (`DP-3`, `HDMI-A-1`, etc.) and collect `eDP-*` buses.
fn drm_connector_map() -> (HashMap<u32, String>, HashSet<u32>) {
    let mut map = HashMap::new();
    let mut edp_buses = HashSet::new();
    let Ok(rd) = fs::read_dir("/sys/class/drm") else {
        return (map, edp_buses);
    };
    for entry in rd.flatten() {
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        let Some(conn) = parse_drm_connector_name(&name) else {
            continue;
        };
        let ddc_link = entry.path().join("ddc");
        let Ok(target) = fs::read_link(&ddc_link) else {
            continue;
        };
        let Some(fname) = target.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        let Some(bus) = fname.strip_prefix("i2c-").and_then(|n| n.parse::<u32>().ok()) else {
            continue;
        };
        if is_internal_edp_connector(&conn) {
            edp_buses.insert(bus);
        } else {
            map.insert(bus, conn);
        }
    }
    (map, edp_buses)
}

fn open_ddc_bus(bus: u32) -> Result<std::fs::File, std::io::Error> {
    let path = format!("/dev/i2c-{bus}");
    let file = OpenOptions::new().read(true).write(true).open(&path)?;
    let rc = unsafe { libc::ioctl(file.as_raw_fd(), I2C_SLAVE as _, DDC_ADDR) };
    if rc < 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(file)
}

fn get_vcp_on_file(file: &mut std::fs::File, vcp: u8) -> Result<VcpValue, String> {
    let pkt = build_get_vcp_packet(vcp);
    file.write_all(&pkt)
        .map_err(|e| format!("i2c write failed: {e}"))?;
    thread::sleep(Duration::from_millis(45));
    let mut reply = [0u8; 12];
    file.read_exact(&mut reply[..11])
        .map_err(|e| format!("i2c read failed: {e}"))?;
    parse_vcp_reply(&reply, vcp)
}

fn get_vcp_with_retry(file: &mut std::fs::File, vcp: u8, retries: usize) -> Result<VcpValue, String> {
    let mut last_err = String::new();
    for attempt in 0..=retries {
        match get_vcp_on_file(file, vcp) {
            Ok(v) => return Ok(v),
            Err(e) => {
                last_err = e;
                if attempt < retries {
                    thread::sleep(Duration::from_millis(55));
                }
            }
        }
    }
    Err(last_err)
}

fn read_bus_name(bus: u32) -> String {
    let sys_name = format!("/sys/bus/i2c/devices/i2c-{bus}/name");
    fs::read_to_string(sys_name)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| format!("Monitor i2c-{bus}"))
}

fn is_likely_gpu_ddc_bus(name: &str) -> bool {
    let lo = name.to_ascii_lowercase();
    if lo.contains("smbus")
        || lo.contains("synopsys")
        || lo.contains("designware")
        || lo.contains("hid")
        || lo.contains("ucsi")
        || lo.contains("battery")
        || lo.contains("thermal")
        || lo.contains("edp")
    {
        return false;
    }
    lo.contains("amdgpu")
        || lo.contains("nvidia")
        || lo.contains("i915")
        || lo.contains("xe")
        || lo.contains("drm")
        || lo.contains("dpddc")
        || lo.contains("ddc")
        || lo.contains("aux")
        || lo.contains("hdmi")
        || lo.contains("displayport")
        || lo.contains("nouveau")
}

/// Probe `/dev/i2c-*` for DDC/CI-capable external monitors (excluding `eDP-*`) and update cache.
pub fn list_displays() -> DdcListResult {
    let (conn_map, edp_buses) = drm_connector_map();

    let Ok(rd) = fs::read_dir(Path::new("/dev")) else {
        return DdcListResult::default();
    };
    let mut buses: Vec<u32> = rd
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            name.strip_prefix("i2c-")?.parse::<u32>().ok()
        })
        .collect();
    buses.sort_unstable();

    let mut displays = Vec::new();
    let mut saw_eacces = false;

    for bus in buses {
        if edp_buses.contains(&bus) {
            continue;
        }
        let connector = conn_map.get(&bus).cloned().unwrap_or_default();
        let bus_name = read_bus_name(bus);
        if connector.is_empty() && !is_likely_gpu_ddc_bus(&bus_name) {
            continue;
        }
        let mut file = match open_ddc_bus(bus) {
            Ok(f) => f,
            Err(e) => {
                if e.kind() == std::io::ErrorKind::PermissionDenied {
                    saw_eacces = true;
                }
                continue;
            }
        };
        let _guard = pace_ddc();
        if let Ok(br) = get_vcp_with_retry(&mut file, VCP_BRIGHTNESS, 1) {
            let ct = get_vcp_with_retry(&mut file, VCP_CONTRAST, 0).ok();
            let pct = ((br.current as f64 / br.max as f64) * 100.0)
                .round()
                .clamp(0.0, 100.0) as u32;
            let display_name = if !connector.is_empty() {
                connector.clone()
            } else {
                bus_name
            };
            displays.push(DdcDisplay {
                id: format!("ddc:i2c-{bus}"),
                bus,
                connector: if connector.is_empty() {
                    format!("i2c-{bus}")
                } else {
                    connector
                },
                name: display_name,
                brightness: br.current,
                max_brightness: br.max,
                percent: pct,
                contrast: ct.map(|c| c.current),
                max_contrast: ct.map(|c| c.max),
            });
        }
    }

    let (status, permission_hint) = if !displays.is_empty() {
        ("ok", None)
    } else if saw_eacces {
        (
            "needs_i2c_group",
            Some(
                "Add user to 'i2c' group (sudo usermod -aG i2c $USER) and load i2c-dev for external monitor DDC/CI control"
                    .to_string(),
            ),
        )
    } else {
        ("no_displays", None)
    };

    let res = DdcListResult {
        displays,
        status,
        permission_hint,
    };
    if let Ok(mut c) = DDC_CACHE.get_or_init(|| Mutex::new(DdcListResult::default())).lock() {
        *c = res.clone();
    }
    res
}

pub fn cached_displays() -> DdcListResult {
    DDC_CACHE
        .get_or_init(|| Mutex::new(DdcListResult::default()))
        .lock()
        .map(|c| c.clone())
        .unwrap_or_default()
}

/// Set a VCP feature (`0x10` brightness or `0x12` contrast) on `/dev/i2c-<bus>` synchronously.
pub fn set_vcp(bus: u32, vcp: u8, value: u16) -> Result<(), String> {
    let (_, edp_buses) = drm_connector_map();
    if edp_buses.contains(&bus) {
        return Err(format!("refusing DDC write to internal eDP bus i2c-{bus}"));
    }
    let _guard = pace_ddc();
    let mut file = open_ddc_bus(bus).map_err(|e| format!("open /dev/i2c-{bus}: {e}"))?;
    let pkt = build_set_vcp_packet(vcp, value);
    file.write_all(&pkt)
        .map_err(|e| format!("DDC write to i2c-{bus}: {e}"))?;
    thread::sleep(Duration::from_millis(45));
    Ok(())
}

/// Set brightness percentage (`0..=100`) on a DDC/CI display synchronously.
pub fn set_brightness_percent(bus: u32, percent: u32) -> Result<u32, String> {
    let pct = percent.min(100);
    set_vcp(bus, VCP_BRIGHTNESS, pct as u16)?;
    update_cached_percent(bus, pct);
    Ok(pct)
}

fn update_cached_percent(bus: u32, pct: u32) {
    if let Ok(mut c) = DDC_CACHE.get_or_init(|| Mutex::new(DdcListResult::default())).lock() {
        for d in &mut c.displays {
            if d.bus == bus {
                d.percent = pct;
                d.brightness = ((pct as f64 / 100.0) * d.max_brightness as f64).round() as u16;
            }
        }
    }
}

/// Coalescing background DDC writer: debounces rapid slider drags (~60ms) so only the latest
/// value per `(bus, vcp)` is transmitted. Sleeps on a `Condvar` (0.0% idle CPU).
type DdcPendingMap = Arc<(Mutex<HashMap<(u32, u8), u16>>, Condvar)>;

struct DdcWriteWorker {
    pending: DdcPendingMap,
}

impl DdcWriteWorker {
    fn global() -> &'static Self {
        DDC_WRITER.get_or_init(|| {
            let pending: DdcPendingMap =
                Arc::new((Mutex::new(HashMap::new()), Condvar::new()));
            let p_ref = pending.clone();
            thread::spawn(move || {
                let (lock, cv) = &*p_ref;
                loop {
                    let batch: Vec<((u32, u8), u16)> = {
                        let Ok(mut map) = lock.lock() else { return };
                        while map.is_empty() {
                            match cv.wait(map) {
                                Ok(m) => map = m,
                                Err(_) => return,
                            }
                        }
                        // Coalesce rapid slider movements over 60ms
                        drop(map);
                        thread::sleep(Duration::from_millis(60));
                        let Ok(mut map) = lock.lock() else { return };
                        map.drain().collect()
                    };
                    for ((bus, vcp), val) in batch {
                        if set_vcp(bus, vcp, val).is_ok() && vcp == VCP_BRIGHTNESS {
                            update_cached_percent(bus, val as u32);
                        }
                    }
                }
            });
            Self { pending }
        })
    }

    fn enqueue(&self, bus: u32, vcp: u8, value: u16) {
        let (lock, cv) = &*self.pending;
        if let Ok(mut map) = lock.lock() {
            map.insert((bus, vcp), value);
            cv.notify_one();
        }
    }
}

/// Queue a coalesced DDC brightness write (`0..=100`) on the background writer thread.
pub fn enqueue_brightness_percent(bus: u32, percent: u32) -> u32 {
    let pct = percent.min(100);
    update_cached_percent(bus, pct);
    DdcWriteWorker::global().enqueue(bus, VCP_BRIGHTNESS, pct as u16);
    pct
}

/// Queue a coalesced DDC brightness write (`0..=100`) to all cached external monitors.
pub fn enqueue_brightness_all(percent: u32) -> usize {
    let pct = percent.min(100);
    let buses: Vec<u32> = cached_displays().displays.into_iter().map(|d| d.bus).collect();
    for bus in &buses {
        enqueue_brightness_percent(*bus, pct);
    }
    buses.len()
}

/// Diagnostic helper for `qsua doctor`: returns `(readable_count, total_i2c, perm_denied)`.
pub fn check_i2c_access() -> (usize, usize, bool) {
    let Ok(rd) = fs::read_dir(Path::new("/dev")) else {
        return (0, 0, false);
    };
    let mut readable = 0usize;
    let mut total = 0usize;
    let mut perm_denied = false;
    for entry in rd.flatten() {
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        if !name.starts_with("i2c-") {
            continue;
        }
        total += 1;
        match OpenOptions::new().read(true).write(true).open(entry.path()) {
            Ok(_) => readable += 1,
            Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => perm_denied = true,
            Err(_) => {}
        }
    }
    (readable, total, perm_denied)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_valid_get_and_set_vcp_packets_with_xor_checksum() {
        let get = build_get_vcp_packet(VCP_BRIGHTNESS);
        assert_eq!(get[0..4], [0x51, 0x82, 0x01, 0x10]);
        assert_eq!(get[4], 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10);

        let set = build_set_vcp_packet(VCP_BRIGHTNESS, 75);
        assert_eq!(set[0..6], [0x51, 0x84, 0x03, 0x10, 0x00, 75]);
        assert_eq!(set[6], 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 75);
    }

    #[test]
    fn parses_valid_vcp_brightness_reply() {
        // 0x6E, len=0x88, opcode=0x02, rc=0x00, vcp=0x10, type=0x00, max=100 (0x00,0x64), cur=75 (0x00,0x4B)
        let mut pkt = [0x6Eu8, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B, 0x00, 0x00];
        let mut chk = 0x50u8;
        for &b in &pkt[..10] {
            chk ^= b;
        }
        pkt[10] = chk;
        let val = parse_vcp_reply(&pkt, VCP_BRIGHTNESS).unwrap();
        assert_eq!(val, VcpValue { current: 75, max: 100 });
    }

    #[test]
    fn rejects_corrupted_vcp_checksum() {
        let pkt = [0x6Eu8, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B, 0xFF, 0x00];
        assert!(parse_vcp_reply(&pkt, VCP_BRIGHTNESS).is_err());
    }

    #[test]
    fn excludes_edp_connectors_from_ddc_mapping() {
        assert_eq!(parse_drm_connector_name("card1-DP-3").as_deref(), Some("DP-3"));
        assert_eq!(parse_drm_connector_name("card0-HDMI-A-1").as_deref(), Some("HDMI-A-1"));
        assert_eq!(parse_drm_connector_name("card0-eDP-1").as_deref(), Some("eDP-1"));
        assert!(is_internal_edp_connector("eDP-1"));
        assert!(is_internal_edp_connector("LVDS-1"));
        assert!(!is_internal_edp_connector("DP-3"));
        assert!(!is_internal_edp_connector("HDMI-A-1"));
    }
}
