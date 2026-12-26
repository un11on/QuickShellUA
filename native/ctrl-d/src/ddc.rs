//! Native DDC/CI external monitor brightness & contrast control over `/dev/i2c-*`.
//!
//! Uses Linux `I2C_SLAVE` (`0x0703`) ioctl to address `0x37` (DDC/CI) with VCP codes
//! `0x10` (Luminance / Brightness) and `0x12` (Contrast). Gracefully falls back when
//! `/dev/i2c-*` permissions are absent (`EACCES`), returning a helpful `permissionHint`.

use serde::Serialize;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::io::AsRawFd;
use std::path::Path;
use std::sync::{Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant};

const I2C_SLAVE: libc::c_ulong = 0x0703;
const DDC_ADDR: libc::c_ulong = 0x37;
pub const VCP_BRIGHTNESS: u8 = 0x10;
pub const VCP_CONTRAST: u8 = 0x12;

static DDC_LOCK: OnceLock<Mutex<Option<Instant>>> = OnceLock::new();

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
    pub name: String,
    pub brightness: u16,
    pub max_brightness: u16,
    pub percent: u32,
    pub contrast: Option<u16>,
    pub max_contrast: Option<u16>,
}

#[derive(Debug, Clone, Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DdcListResult {
    pub displays: Vec<DdcDisplay>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub permission_hint: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VcpValue {
    pub current: u16,
    pub max: u16,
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

fn open_ddc_bus(bus: u32) -> Result<std::fs::File, std::io::Error> {
    let path = format!("/dev/i2c-{bus}");
    let file = OpenOptions::new().read(true).write(true).open(&path)?;
    let rc = unsafe { libc::ioctl(file.as_raw_fd(), I2C_SLAVE, DDC_ADDR) };
    if rc < 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(file)
}

fn get_vcp_on_file(file: &mut std::fs::File, vcp: u8) -> Result<VcpValue, String> {
    let chk = 0x6Eu8 ^ 0x51 ^ 0x82 ^ 0x01 ^ vcp;
    let pkt = [0x51u8, 0x82, 0x01, vcp, chk];
    file.write_all(&pkt)
        .map_err(|e| format!("i2c write failed: {e}"))?;
    thread::sleep(Duration::from_millis(45));
    let mut reply = [0u8; 12];
    file.read_exact(&mut reply[..11])
        .map_err(|e| format!("i2c read failed: {e}"))?;
    parse_vcp_reply(&reply, vcp)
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
    // Skip obvious non-display SMBus/ACPI/touchpad controllers to avoid slow probes
    if lo.contains("smbus")
        || lo.contains("synopsys")
        || lo.contains("designware")
        || lo.contains("hid")
        || lo.contains("ucsi")
        || lo.contains("battery")
        || lo.contains("thermal")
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

/// Probe `/dev/i2c-*` for DDC/CI-capable external monitors.
pub fn list_displays() -> DdcListResult {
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
        let bus_name = read_bus_name(bus);
        if !is_likely_gpu_ddc_bus(&bus_name) {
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
        if let Ok(br) = get_vcp_on_file(&mut file, VCP_BRIGHTNESS) {
            let ct = get_vcp_on_file(&mut file, VCP_CONTRAST).ok();
            let pct = ((br.current as f64 / br.max as f64) * 100.0)
                .round()
                .clamp(0.0, 100.0) as u32;
            displays.push(DdcDisplay {
                id: format!("ddc:i2c-{bus}"),
                bus,
                name: bus_name,
                brightness: br.current,
                max_brightness: br.max,
                percent: pct,
                contrast: ct.map(|c| c.current),
                max_contrast: ct.map(|c| c.max),
            });
        }
    }

    let permission_hint = if displays.is_empty() && saw_eacces {
        Some("Add user to 'i2c' group (sudo usermod -aG i2c $USER) for external monitor DDC/CI control".to_string())
    } else {
        None
    };

    DdcListResult {
        displays,
        permission_hint,
    }
}

/// Set a VCP feature (`0x10` brightness or `0x12` contrast) on `/dev/i2c-<bus>`.
pub fn set_vcp(bus: u32, vcp: u8, value: u16) -> Result<(), String> {
    let _guard = pace_ddc();
    let mut file = open_ddc_bus(bus).map_err(|e| format!("open /dev/i2c-{bus}: {e}"))?;
    let hi = ((value >> 8) & 0xFF) as u8;
    let lo = (value & 0xFF) as u8;
    let chk = 0x6Eu8 ^ 0x51 ^ 0x84 ^ 0x03 ^ vcp ^ hi ^ lo;
    let pkt = [0x51u8, 0x84, 0x03, vcp, hi, lo, chk];
    file.write_all(&pkt)
        .map_err(|e| format!("DDC write to i2c-{bus}: {e}"))?;
    thread::sleep(Duration::from_millis(45));
    Ok(())
}

/// Set brightness percentage (`0..=100`) on a DDC/CI display (`ddc:i2c-<bus>` or numeric bus).
pub fn set_brightness_percent(bus: u32, percent: u32) -> Result<u32, String> {
    let pct = percent.min(100);
    set_vcp(bus, VCP_BRIGHTNESS, pct as u16)?;
    Ok(pct)
}

#[cfg(test)]
mod tests {
    use super::*;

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
}
