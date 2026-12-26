use image::codecs::png::{CompressionType, FilterType, PngEncoder};
use image::{ColorType, ImageEncoder};
use serde::Serialize;
use std::env;
use std::fs::{self, File};
use std::io::BufWriter;
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use wayland_client::protocol::{wl_buffer, wl_output, wl_registry, wl_shm, wl_shm_pool};
use wayland_client::{Connection, Dispatch, QueueHandle, WEnum};
use wayland_protocols::xdg::xdg_output::zv1::client::{zxdg_output_manager_v1, zxdg_output_v1};
use wayland_protocols_wlr::screencopy::v1::client::{
    zwlr_screencopy_frame_v1, zwlr_screencopy_manager_v1,
};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MonitorInfo {
    pub name: String,
    pub x: i32,
    pub y: i32,
    pub logical_w: u32,
    pub logical_h: u32,
    pub phys_w: u32,
    pub phys_h: u32,
    pub scale: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WindowRect {
    pub title: String,
    pub class: String,
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

pub struct CapturedFrame {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
    pub monitor: MonitorInfo,
    pub windows: Vec<WindowRect>,
}

/// RAII guard that removes the temporary freeze PNG when dropped.
pub struct TempFileGuard {
    pub path: PathBuf,
}

impl TempFileGuard {
    pub fn new(path: PathBuf) -> Self {
        Self { path }
    }
}

impl Drop for TempFileGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
    }
}

pub fn runtime_dir() -> PathBuf {
    env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            let uid = unsafe { libc::getuid() };
            PathBuf::from(format!("/run/user/{uid}"))
        })
}

/// Removes orphaned `qsua-shot-*.png` files older than 10 minutes in `$XDG_RUNTIME_DIR`.
pub fn cleanup_stale_shots() {
    let dir = runtime_dir();
    let Ok(entries) = fs::read_dir(&dir) else { return };
    let cutoff = SystemTime::now()
        .checked_sub(Duration::from_secs(600))
        .unwrap_or(UNIX_EPOCH);
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if !s.starts_with("qsua-shot-") || !s.ends_with(".png") {
            continue;
        }
        if let Ok(meta) = entry.metadata() {
            if let Ok(modified) = meta.modified() {
                if modified < cutoff {
                    let _ = fs::remove_file(entry.path());
                }
            }
        }
    }
}

pub fn unique_runtime_png(prefix: &str) -> PathBuf {
    let pid = std::process::id();
    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    runtime_dir().join(format!("{prefix}-{pid}-{ts}.png"))
}

/// Fast tmpfs PNG writer (`CompressionType::Fast` + `FilterType::NoFilter`).
pub fn write_fast_png(path: &Path, width: u32, height: u32, rgba: &[u8]) -> Result<(), String> {
    let file = File::create(path).map_err(|e| format!("create {}: {e}", path.display()))?;
    let writer = BufWriter::new(file);
    let enc = PngEncoder::new_with_quality(writer, CompressionType::Fast, FilterType::NoFilter);
    enc.write_image(rgba, width, height, ColorType::Rgba8.into())
        .map_err(|e| format!("encode png: {e}"))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShmPixelFormat {
    Argb8888,
    Xrgb8888,
    Abgr8888,
    Xbgr8888,
    Xbgr2101010,
    Abgr2101010,
    Xrgb2101010,
    Argb2101010,
}

impl ShmPixelFormat {
    fn from_wl(fmt: wl_shm::Format) -> Option<Self> {
        match fmt {
            wl_shm::Format::Argb8888 => Some(Self::Argb8888),
            wl_shm::Format::Xrgb8888 => Some(Self::Xrgb8888),
            wl_shm::Format::Abgr8888 => Some(Self::Abgr8888),
            wl_shm::Format::Xbgr8888 => Some(Self::Xbgr8888),
            wl_shm::Format::Xbgr2101010 => Some(Self::Xbgr2101010),
            wl_shm::Format::Abgr2101010 => Some(Self::Abgr2101010),
            wl_shm::Format::Xrgb2101010 => Some(Self::Xrgb2101010),
            wl_shm::Format::Argb2101010 => Some(Self::Argb2101010),
            _ => None,
        }
    }
}

/// Converts raw Wayland SHM bytes into canonical tightly-packed `RGBA8`, handling
/// pixel formats (8-bit and 10-bit) and `Y_INVERT`.
pub fn convert_shm_to_rgba(
    raw: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    fmt: ShmPixelFormat,
    y_invert: bool,
) -> Vec<u8> {
    let w = width as usize;
    let h = height as usize;
    let st = stride as usize;
    let mut out = vec![0u8; w * h * 4];

    for dst_y in 0..h {
        let src_y = if y_invert { h - 1 - dst_y } else { dst_y };
        let src_row = src_y * st;
        let dst_row = dst_y * w * 4;
        for x in 0..w {
            let si = src_row + x * 4;
            let di = dst_row + x * 4;
            if si + 3 >= raw.len() {
                continue;
            }
            match fmt {
                ShmPixelFormat::Argb8888 => {
                    out[di] = raw[si + 2];
                    out[di + 1] = raw[si + 1];
                    out[di + 2] = raw[si];
                    out[di + 3] = raw[si + 3];
                }
                ShmPixelFormat::Xrgb8888 => {
                    out[di] = raw[si + 2];
                    out[di + 1] = raw[si + 1];
                    out[di + 2] = raw[si];
                    out[di + 3] = 255;
                }
                ShmPixelFormat::Abgr8888 => {
                    out[di] = raw[si];
                    out[di + 1] = raw[si + 1];
                    out[di + 2] = raw[si + 2];
                    out[di + 3] = raw[si + 3];
                }
                ShmPixelFormat::Xbgr8888 => {
                    out[di] = raw[si];
                    out[di + 1] = raw[si + 1];
                    out[di + 2] = raw[si + 2];
                    out[di + 3] = 255;
                }
                ShmPixelFormat::Xbgr2101010 | ShmPixelFormat::Abgr2101010 => {
                    let px = u32::from_le_bytes([raw[si], raw[si + 1], raw[si + 2], raw[si + 3]]);
                    let r = ((px & 0x3ff) >> 2) as u8;
                    let g = (((px >> 10) & 0x3ff) >> 2) as u8;
                    let b = (((px >> 20) & 0x3ff) >> 2) as u8;
                    out[di] = r;
                    out[di + 1] = g;
                    out[di + 2] = b;
                    out[di + 3] = 255;
                }
                ShmPixelFormat::Xrgb2101010 | ShmPixelFormat::Argb2101010 => {
                    let px = u32::from_le_bytes([raw[si], raw[si + 1], raw[si + 2], raw[si + 3]]);
                    let b = ((px & 0x3ff) >> 2) as u8;
                    let g = (((px >> 10) & 0x3ff) >> 2) as u8;
                    let r = (((px >> 20) & 0x3ff) >> 2) as u8;
                    out[di] = r;
                    out[di + 1] = g;
                    out[di + 2] = b;
                    out[di + 3] = 255;
                }
            }
        }
    }
    out
}

fn query_hyprland_context(preferred_output: Option<&str>) -> (Option<MonitorInfo>, Vec<WindowRect>) {
    let monitors = hypr_ipc::json("j/monitors");
    let Some(mon_arr) = monitors.as_array() else {
        return (None, Vec::new());
    };
    if mon_arr.is_empty() {
        return (None, Vec::new());
    }

    let cursor = hypr_ipc::json("j/cursorpos");
    let cx = cursor.get("x").and_then(|v| v.as_f64());
    let cy = cursor.get("y").and_then(|v| v.as_f64());

    let pick_mon = |m: &serde_json::Value| -> (i64, i64, MonitorInfo) {
        let id = m.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
        let ws_id = m
            .get("activeWorkspace")
            .and_then(|w| w.get("id"))
            .and_then(|v| v.as_i64())
            .unwrap_or(-1);
        let name = m
            .get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let x = m.get("x").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
        let y = m.get("y").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
        let phys_w = m.get("width").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
        let phys_h = m.get("height").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
        let scale = m
            .get("scale")
            .and_then(|v| v.as_f64())
            .filter(|s| *s > 0.0)
            .unwrap_or(1.0);
        let transform = m.get("transform").and_then(|v| v.as_u64()).unwrap_or(0);
        let (eff_w, eff_h) = if transform % 2 == 1 {
            (phys_h, phys_w)
        } else {
            (phys_w, phys_h)
        };
        let logical_w = (f64::from(eff_w) / scale).round().max(1.0) as u32;
        let logical_h = (f64::from(eff_h) / scale).round().max(1.0) as u32;
        (
            id,
            ws_id,
            MonitorInfo {
                name,
                x,
                y,
                logical_w,
                logical_h,
                phys_w: eff_w,
                phys_h: eff_h,
                scale,
            },
        )
    };

    let parsed: Vec<(i64, i64, bool, MonitorInfo)> = mon_arr
        .iter()
        .map(|m| {
            let focused = m.get("focused").and_then(|v| v.as_bool()).unwrap_or(false);
            let (id, ws_id, info) = pick_mon(m);
            (id, ws_id, focused, info)
        })
        .collect();

    let selected = preferred_output
        .and_then(|want| parsed.iter().find(|(_, _, _, info)| info.name == want))
        .or_else(|| {
            if let (Some(x), Some(y)) = (cx, cy) {
                parsed.iter().find(|(_, _, _, info)| {
                    x >= f64::from(info.x)
                        && x < f64::from(info.x + info.logical_w as i32)
                        && y >= f64::from(info.y)
                        && y < f64::from(info.y + info.logical_h as i32)
                })
            } else {
                None
            }
        })
        .or_else(|| parsed.iter().find(|(_, _, focused, _)| *focused))
        .or_else(|| parsed.first());

    let Some((target_mon_id, active_ws_id, _, mon_info)) = selected.cloned() else {
        return (None, Vec::new());
    };

    // Visible windows on this monitor's active workspace, sorted by focusHistoryID (topmost first)
    let mut windows_with_z: Vec<(i64, WindowRect)> = Vec::new();
    let clients = hypr_ipc::json("j/clients");
    if let Some(arr) = clients.as_array() {
        for c in arr {
            let mapped = c.get("mapped").and_then(|v| v.as_bool()).unwrap_or(false);
            let hidden = c.get("hidden").and_then(|v| v.as_bool()).unwrap_or(false);
            if !mapped || hidden {
                continue;
            }
            let mon_id = c.get("monitor").and_then(|v| v.as_i64()).unwrap_or(-1);
            let ws_id = c
                .get("workspace")
                .and_then(|w| w.get("id"))
                .and_then(|v| v.as_i64())
                .unwrap_or(-999);
            if mon_id != target_mon_id || ws_id != active_ws_id {
                continue;
            }
            let at = c.get("at").and_then(|v| v.as_array());
            let size = c.get("size").and_then(|v| v.as_array());
            let (Some(at), Some(size)) = (at, size) else {
                continue;
            };
            if at.len() < 2 || size.len() < 2 {
                continue;
            }
            let gx = at[0].as_i64().unwrap_or(0) as i32;
            let gy = at[1].as_i64().unwrap_or(0) as i32;
            let gw = size[0].as_i64().unwrap_or(0) as i32;
            let gh = size[1].as_i64().unwrap_or(0) as i32;
            if gw <= 4 || gh <= 4 {
                continue;
            }

            // Translate to local logical coordinates of target monitor & clamp
            let lx0 = (gx - mon_info.x).clamp(0, mon_info.logical_w as i32);
            let ly0 = (gy - mon_info.y).clamp(0, mon_info.logical_h as i32);
            let lx1 = (gx + gw - mon_info.x).clamp(0, mon_info.logical_w as i32);
            let ly1 = (gy + gh - mon_info.y).clamp(0, mon_info.logical_h as i32);
            if lx1 <= lx0 + 4 || ly1 <= ly0 + 4 {
                continue;
            }

            let z = c
                .get("focusHistoryID")
                .and_then(|v| v.as_i64())
                .unwrap_or(9999);
            let title = c
                .get("title")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let class = c
                .get("class")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            windows_with_z.push((
                z,
                WindowRect {
                    title,
                    class,
                    x: lx0,
                    y: ly0,
                    w: lx1 - lx0,
                    h: ly1 - ly0,
                },
            ));
        }
    }
    windows_with_z.sort_by_key(|(z, _)| *z);
    let windows = windows_with_z.into_iter().map(|(_, w)| w).collect();
    (Some(mon_info), windows)
}

struct OutputEntry {
    global_name: u32,
    wl: wl_output::WlOutput,
    name: String,
    _xdg: Option<zxdg_output_v1::ZxdgOutputV1>,
}

struct CaptureState {
    shm: Option<wl_shm::WlShm>,
    screencopy_mgr: Option<zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1>,
    xdg_output_mgr: Option<zxdg_output_manager_v1::ZxdgOutputManagerV1>,
    outputs: Vec<OutputEntry>,

    buf_format: Option<ShmPixelFormat>,
    buf_wl_format: Option<wl_shm::Format>,
    buf_width: u32,
    buf_height: u32,
    buf_stride: u32,
    y_invert: bool,
    ready: bool,
    failed: bool,
    buffer_done: bool,
}

impl Dispatch<wl_registry::WlRegistry, ()> for CaptureState {
    fn event(
        state: &mut Self,
        reg: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_registry::Event::Global {
            name,
            interface,
            version,
        } = event
        {
            match interface.as_str() {
                "wl_shm" => {
                    state.shm = Some(reg.bind::<wl_shm::WlShm, _, _>(name, version.min(1), qh, ()));
                }
                "zwlr_screencopy_manager_v1" => {
                    state.screencopy_mgr = Some(
                        reg.bind::<zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1, _, _>(
                            name,
                            version.min(3),
                            qh,
                            (),
                        ),
                    );
                }
                "zxdg_output_manager_v1" => {
                    state.xdg_output_mgr = Some(
                        reg.bind::<zxdg_output_manager_v1::ZxdgOutputManagerV1, _, _>(
                            name,
                            version.min(3),
                            qh,
                            (),
                        ),
                    );
                }
                "wl_output" => {
                    let wl = reg.bind::<wl_output::WlOutput, _, _>(name, version.min(4), qh, name);
                    state.outputs.push(OutputEntry {
                        global_name: name,
                        wl,
                        name: String::new(),
                        _xdg: None,
                    });
                }
                _ => {}
            }
        }
    }
}

impl Dispatch<wl_shm::WlShm, ()> for CaptureState {
    fn event(
        _: &mut Self,
        _: &wl_shm::WlShm,
        _: wl_shm::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<wl_shm_pool::WlShmPool, ()> for CaptureState {
    fn event(
        _: &mut Self,
        _: &wl_shm_pool::WlShmPool,
        _: wl_shm_pool::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<wl_buffer::WlBuffer, ()> for CaptureState {
    fn event(
        _: &mut Self,
        _: &wl_buffer::WlBuffer,
        _: wl_buffer::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<wl_output::WlOutput, u32> for CaptureState {
    fn event(
        state: &mut Self,
        _: &wl_output::WlOutput,
        event: wl_output::Event,
        global_name: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Name { name } = event {
            if let Some(o) = state.outputs.iter_mut().find(|o| o.global_name == *global_name) {
                if o.name.is_empty() {
                    o.name = name;
                }
            }
        }
    }
}

impl Dispatch<zxdg_output_manager_v1::ZxdgOutputManagerV1, ()> for CaptureState {
    fn event(
        _: &mut Self,
        _: &zxdg_output_manager_v1::ZxdgOutputManagerV1,
        _: zxdg_output_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<zxdg_output_v1::ZxdgOutputV1, u32> for CaptureState {
    fn event(
        state: &mut Self,
        _: &zxdg_output_v1::ZxdgOutputV1,
        event: zxdg_output_v1::Event,
        global_name: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let zxdg_output_v1::Event::Name { name } = event {
            if let Some(o) = state.outputs.iter_mut().find(|o| o.global_name == *global_name) {
                if o.name.is_empty() {
                    o.name = name;
                }
            }
        }
    }
}

impl Dispatch<zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1, ()> for CaptureState {
    fn event(
        _: &mut Self,
        _: &zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1,
        _: zwlr_screencopy_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1, ()> for CaptureState {
    fn event(
        state: &mut Self,
        _: &zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1,
        event: zwlr_screencopy_frame_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_screencopy_frame_v1::Event::Buffer {
                format: WEnum::Value(wl_fmt),
                width,
                height,
                stride,
            } => {
                if let Some(pf) = ShmPixelFormat::from_wl(wl_fmt) {
                    // Prefer 8-bit formats over 10-bit if multiple Buffer events arrive
                    let prefer = state.buf_format.is_none()
                        || matches!(
                            pf,
                            ShmPixelFormat::Argb8888
                                | ShmPixelFormat::Xrgb8888
                                | ShmPixelFormat::Abgr8888
                                | ShmPixelFormat::Xbgr8888
                        );
                    if prefer {
                        state.buf_format = Some(pf);
                        state.buf_wl_format = Some(wl_fmt);
                        state.buf_width = width;
                        state.buf_height = height;
                        state.buf_stride = stride;
                    }
                }
            }
            zwlr_screencopy_frame_v1::Event::BufferDone => {
                state.buffer_done = true;
            }
            zwlr_screencopy_frame_v1::Event::Flags {
                flags: WEnum::Value(f),
            } => {
                state.y_invert = f.contains(zwlr_screencopy_frame_v1::Flags::YInvert);
            }
            zwlr_screencopy_frame_v1::Event::Ready { .. } => {
                state.ready = true;
            }
            zwlr_screencopy_frame_v1::Event::Failed => {
                state.failed = true;
            }
            _ => {}
        }
    }
}

/// Captures the target (or cursor/focused) output via `zwlr_screencopy_manager_v1` into RGBA8.
pub fn capture_screen(preferred_output: Option<&str>) -> Result<CapturedFrame, String> {
    let (hypr_mon, windows) = query_hyprland_context(preferred_output);
    let wanted_name = preferred_output
        .map(String::from)
        .or_else(|| hypr_mon.as_ref().map(|m| m.name.clone()));

    let conn = Connection::connect_to_env().map_err(|e| format!("Wayland connect failed: {e}"))?;
    let mut eq = conn.new_event_queue();
    let qh = eq.handle();

    let mut state = CaptureState {
        shm: None,
        screencopy_mgr: None,
        xdg_output_mgr: None,
        outputs: Vec::new(),
        buf_format: None,
        buf_wl_format: None,
        buf_width: 0,
        buf_height: 0,
        buf_stride: 0,
        y_invert: false,
        ready: false,
        failed: false,
        buffer_done: false,
    };

    let _registry = conn.display().get_registry(&qh, ());
    eq.roundtrip(&mut state)
        .map_err(|e| format!("Wayland roundtrip 1 failed: {e}"))?;

    // Request xdg_output names as fallback for wl_output < v4
    if let Some(ref xdg_mgr) = state.xdg_output_mgr {
        for out in &mut state.outputs {
            if out.name.is_empty() {
                out._xdg = Some(xdg_mgr.get_xdg_output(&out.wl, &qh, out.global_name));
            }
        }
    }
    eq.roundtrip(&mut state)
        .map_err(|e| format!("Wayland roundtrip 2 failed: {e}"))?;

    let shm = state
        .shm
        .clone()
        .ok_or_else(|| "wl_shm global not available".to_string())?;
    let mgr = state
        .screencopy_mgr
        .clone()
        .ok_or_else(|| "zwlr_screencopy_manager_v1 not available".to_string())?;

    let target_output = wanted_name
        .as_deref()
        .and_then(|want| state.outputs.iter().find(|o| o.name == want))
        .or_else(|| state.outputs.first())
        .ok_or_else(|| "no wl_output found".to_string())?;

    let output_name = target_output.name.clone();
    let frame = mgr.capture_output(0, &target_output.wl, &qh, ());

    // Wait for Buffer / BufferDone
    for _ in 0..8 {
        eq.roundtrip(&mut state)
            .map_err(|e| format!("Wayland buffer roundtrip failed: {e}"))?;
        if state.failed {
            return Err("screencopy frame failed before buffer".to_string());
        }
        if state.buffer_done || state.buf_format.is_some() {
            break;
        }
    }

    let fmt = state
        .buf_format
        .ok_or_else(|| "unsupported or missing SHM pixel format".to_string())?;
    let wl_fmt = state
        .buf_wl_format
        .ok_or_else(|| "missing wl_shm format".to_string())?;
    let width = state.buf_width;
    let height = state.buf_height;
    let stride = state.buf_stride;
    if width == 0 || height == 0 || stride == 0 {
        return Err("invalid screencopy buffer dimensions".to_string());
    }
    let byte_len = (stride as usize) * (height as usize);

    // Allocate anonymous SHM buffer via memfd_create + mmap
    let raw_fd = unsafe { libc::memfd_create(c"qsua-shot".as_ptr(), libc::MFD_CLOEXEC) };
    if raw_fd < 0 {
        return Err("memfd_create failed".to_string());
    }
    let owned_fd = unsafe { OwnedFd::from_raw_fd(raw_fd) };
    if unsafe { libc::ftruncate(owned_fd.as_raw_fd(), byte_len as libc::off_t) } != 0 {
        return Err("ftruncate memfd failed".to_string());
    }

    let pool = shm.create_pool(owned_fd.as_fd(), byte_len as i32, &qh, ());
    let wl_buf = pool.create_buffer(0, width as i32, height as i32, stride as i32, wl_fmt, &qh, ());
    frame.copy(&wl_buf);

    while !state.ready && !state.failed {
        eq.blocking_dispatch(&mut state)
            .map_err(|e| format!("Wayland dispatch failed: {e}"))?;
    }

    if state.failed {
        wl_buf.destroy();
        pool.destroy();
        frame.destroy();
        return Err("screencopy copy failed".to_string());
    }

    let ptr = unsafe {
        libc::mmap(
            std::ptr::null_mut(),
            byte_len,
            libc::PROT_READ,
            libc::MAP_SHARED,
            owned_fd.as_raw_fd(),
            0,
        )
    };
    if ptr == libc::MAP_FAILED {
        wl_buf.destroy();
        pool.destroy();
        frame.destroy();
        return Err("mmap screencopy buffer failed".to_string());
    }

    let rgba = {
        let slice = unsafe { std::slice::from_raw_parts(ptr as *const u8, byte_len) };
        convert_shm_to_rgba(slice, width, height, stride, fmt, state.y_invert)
    };

    unsafe {
        libc::munmap(ptr, byte_len);
    }
    wl_buf.destroy();
    pool.destroy();
    frame.destroy();

    let monitor = match hypr_mon {
        Some(mut m) => {
            m.phys_w = width;
            m.phys_h = height;
            if m.logical_w == 0 {
                m.logical_w = (f64::from(width) / m.scale).round().max(1.0) as u32;
            }
            if m.logical_h == 0 {
                m.logical_h = (f64::from(height) / m.scale).round().max(1.0) as u32;
            }
            m
        }
        None => MonitorInfo {
            name: output_name,
            x: 0,
            y: 0,
            logical_w: width,
            logical_h: height,
            phys_w: width,
            phys_h: height,
            scale: 1.0,
        },
    };

    Ok(CapturedFrame {
        width,
        height,
        rgba,
        monitor,
        windows,
    })
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PrelockFrame {
    pub output: String,
    pub path: String,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PrelockResult {
    pub gen: String,
    pub frames: Vec<PrelockFrame>,
    pub elapsed_ms: u64,
    pub timed_out: bool,
}

fn sanitize_output_name(name: &str) -> String {
    let mut s = String::with_capacity(name.len());
    for c in name.chars() {
        if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
            s.push(c);
        } else {
            s.push('_');
        }
    }
    if s.is_empty() {
        "output".to_string()
    } else {
        s
    }
}

fn downscale_half_rgba(rgba: &[u8], w: u32, h: u32) -> (Vec<u8>, u32, u32) {
    let nw = (w / 2).max(1);
    let nh = (h / 2).max(1);
    let mut out = vec![0u8; (nw as usize) * (nh as usize) * 4];
    for y in 0..nh as usize {
        let sy = (y * 2).min((h - 1) as usize);
        let row_src = sy * (w as usize) * 4;
        let row_dst = y * (nw as usize) * 4;
        for x in 0..nw as usize {
            let sx = (x * 2).min((w - 1) as usize);
            let si = row_src + sx * 4;
            let di = row_dst + x * 4;
            out[di] = rgba[si];
            out[di + 1] = rgba[si + 1];
            out[di + 2] = rgba[si + 2];
            out[di + 3] = 255;
        }
    }
    (out, nw, nh)
}

/// Captures all active `wl_output`s into `$XDG_RUNTIME_DIR/qsua-prelock-<gen>-<output>.png`
/// with a strict 400 ms hard deadline so screen locking is never delayed.
pub fn capture_prelock(deadline_ms: u64) -> Result<PrelockResult, String> {
    use std::os::unix::fs::PermissionsExt;
    let t0 = std::time::Instant::now();
    let deadline = t0 + Duration::from_millis(deadline_ms.clamp(100, 1000));
    let gen = format!(
        "{}-{}",
        std::process::id(),
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(0)
    );

    // Discover active output names via Hyprland IPC (or single default capture)
    let mut output_names: Vec<String> = hypr_ipc::json("j/monitors")
        .as_array()
        .cloned()
        .map(|arr| {
            arr.iter()
                .filter(|m| !m.get("disabled").and_then(|b| b.as_bool()).unwrap_or(false))
                .filter_map(|m| m.get("name").and_then(|n| n.as_str()).map(String::from))
                .collect()
        })
        .unwrap_or_default();
    if output_names.is_empty() {
        output_names.push(String::new());
    }

    let dir = runtime_dir();
    let mut frames = Vec::new();
    let mut timed_out = false;

    for name in output_names {
        if std::time::Instant::now() >= deadline {
            timed_out = true;
            break;
        }
        let pref = if name.is_empty() {
            None
        } else {
            Some(name.as_str())
        };
        let Ok(cap) = capture_screen(pref) else {
            continue;
        };
        if std::time::Instant::now() >= deadline {
            timed_out = true;
            break;
        }
        let (buf, w, h) = if cap.width > 1920 {
            downscale_half_rgba(&cap.rgba, cap.width, cap.height)
        } else {
            (cap.rgba, cap.width, cap.height)
        };
        let out_name = if cap.monitor.name.is_empty() {
            name.clone()
        } else {
            cap.monitor.name.clone()
        };
        let safe_name = sanitize_output_name(&out_name);
        let path = dir.join(format!("qsua-prelock-{gen}-{safe_name}.png"));
        if write_fast_png(&path, w, h, &buf).is_ok() {
            let _ = fs::set_permissions(&path, fs::Permissions::from_mode(0o600));
            frames.push(PrelockFrame {
                output: out_name,
                path: path.to_string_lossy().to_string(),
                width: w,
                height: h,
            });
        }
    }

    Ok(PrelockResult {
        gen,
        frames,
        elapsed_ms: t0.elapsed().as_millis() as u64,
        timed_out,
    })
}

/// Remove pre-lock PNGs from `$XDG_RUNTIME_DIR`.
/// When `gen` is `Some(g)`, removes `qsua-prelock-<g>-*.png`; when `None`, removes all `qsua-prelock-*.png`.
pub fn cleanup_prelock(gen: Option<&str>) -> usize {
    cleanup_prelock_in_dir(&runtime_dir(), gen)
}

pub fn cleanup_prelock_in_dir(dir: &Path, gen: Option<&str>) -> usize {
    let Ok(entries) = fs::read_dir(dir) else {
        return 0;
    };
    let prefix = match gen.filter(|s| !s.is_empty()) {
        Some(g) => format!("qsua-prelock-{g}-"),
        None => "qsua-prelock-".to_string(),
    };
    let mut removed = 0usize;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if s.starts_with(&prefix) && s.ends_with(".png") && fs::remove_file(entry.path()).is_ok() {
            removed += 1;
        }
    }
    removed
}

#[cfg(test)]
mod prelock_tests {
    use super::*;

    #[test]
    fn cleanup_prelock_removes_only_matching_gen() {
        let dir = env::temp_dir().join(format!("qsua-prelock-test-{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);
        let f1 = dir.join("qsua-prelock-gen1-eDP-1.png");
        let f2 = dir.join("qsua-prelock-gen2-eDP-1.png");
        let other = dir.join("keep-me.png");
        fs::write(&f1, b"1").unwrap();
        fs::write(&f2, b"2").unwrap();
        fs::write(&other, b"3").unwrap();

        let n1 = cleanup_prelock_in_dir(&dir, Some("gen1"));
        assert_eq!(n1, 1);
        assert!(!f1.exists());
        assert!(f2.exists());
        assert!(other.exists());

        let n2 = cleanup_prelock_in_dir(&dir, None);
        assert_eq!(n2, 1);
        assert!(!f2.exists());
        assert!(other.exists());

        let _ = fs::remove_dir_all(&dir);
    }
}
