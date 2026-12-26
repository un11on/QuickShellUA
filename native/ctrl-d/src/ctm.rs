//! Native Hyprland Night Light via `hyprland-ctm-control-v1` (BSD-3-Clause XML + MIT wayland-scanner).
//!
//! Computes a 3x3 Color Transform Matrix (CTM) from correlated color temperature (1500K..6500K)
//! using the Kang et al. (2002) CIE 1931 Planckian locus spline converted to linear sRGB relative
//! to D65, with all matrix entries guaranteed finite and `>= 0.0`.

use serde::{Deserialize, Serialize};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use wayland_client::protocol::{wl_output, wl_registry};
use wayland_client::{Connection, Dispatch, EventQueue, QueueHandle};

#[allow(dead_code, non_camel_case_types, non_upper_case_globals, clippy::all)]
pub mod proto {
    use wayland_client;
    use wayland_client::protocol::*;
    pub mod __interfaces {
        use wayland_client::backend as wayland_backend;
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/hyprland-ctm-control-v1.xml");
    }
    use self::__interfaces::*;
    wayland_scanner::generate_client_code!("protocols/hyprland-ctm-control-v1.xml");
}

use proto::hyprland_ctm_control_manager_v1::{self, HyprlandCtmControlManagerV1};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct NightLightState {
    pub available: bool,
    pub blocked: bool,
    pub enabled: bool,
    pub temperature: u32,
    pub gamma: f64,
    pub schedule_enabled: bool,
    pub start_hour: u32,
    pub start_minute: u32,
    pub end_hour: u32,
    pub end_minute: u32,
    pub pause_on_fullscreen: bool,
    pub paused_by_fullscreen: bool,
    pub active_now: bool,
}

impl Default for NightLightState {
    fn default() -> Self {
        Self {
            available: false,
            blocked: false,
            enabled: false,
            temperature: 4500,
            gamma: 1.0,
            schedule_enabled: false,
            start_hour: 21,
            start_minute: 0,
            end_hour: 7,
            end_minute: 0,
            pause_on_fullscreen: false,
            paused_by_fullscreen: false,
            active_now: false,
        }
    }
}

#[derive(Debug, Clone, Default)]
pub struct NightLightPatch {
    pub enabled: Option<bool>,
    pub temperature: Option<u32>,
    pub gamma: Option<f64>,
    pub schedule_enabled: Option<bool>,
    pub start_hour: Option<u32>,
    pub start_minute: Option<u32>,
    pub end_hour: Option<u32>,
    pub end_minute: Option<u32>,
    pub pause_on_fullscreen: Option<bool>,
    pub fullscreen_active: Option<bool>,
}

/// Convert correlated color temperature in Kelvin (`1500..=6500`) to CIE 1931 `(x, y)`
/// via the Kang et al. (2002) Planckian locus spline.
fn cct_to_cie_xy(temp_k: f64) -> (f64, f64) {
    let t = temp_k.clamp(1667.0, 25000.0);
    let x = if t <= 4000.0 {
        -0.2661239e9 / (t * t * t) - 0.2343589e6 / (t * t) + 0.8776956e3 / t + 0.179910
    } else {
        -3.0258469e9 / (t * t * t) + 2.1070379e6 / (t * t) + 0.2226347e3 / t + 0.240390
    };
    let y = if t <= 2222.0 {
        -1.1063814 * x * x * x - 1.34811020 * x * x + 2.18555832 * x - 0.20219683
    } else if t <= 4000.0 {
        -0.9549476 * x * x * x - 1.37418593 * x * x + 2.09137015 * x - 0.16748867
    } else {
        3.0817580 * x * x * x - 5.87338670 * x * x + 3.75112997 * x - 0.37001483
    };
    (x, y.max(1e-5))
}

fn cie_xy_to_linear_rgb(x: f64, y: f64) -> (f64, f64, f64) {
    let big_y = 1.0;
    let big_x = (big_y / y) * x;
    let big_z = (big_y / y) * (1.0 - x - y);
    // IEC 61966-2-1 XYZ -> linear sRGB
    let r = 3.2404542 * big_x - 1.5371385 * big_y - 0.4985314 * big_z;
    let g = -0.9692660 * big_x + 1.8760108 * big_y + 0.0415560 * big_z;
    let b = 0.0556434 * big_x - 0.2040259 * big_y + 1.0572252 * big_z;
    (r.max(0.0), g.max(0.0), b.max(0.0))
}

pub const IDENTITY: [f64; 9] = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];

/// Compute a 3x3 row-major CTM for `temp_k` (`1500..=6500`) and `gamma` (`0.5..=1.5`).
/// At `6500K` and `gamma = 1.0` this returns the exact identity matrix.
/// All returned elements are guaranteed finite and `>= 0.0`.
pub fn compute_ctm_matrix(temp_k: u32, gamma: f64) -> [f64; 9] {
    let t = temp_k.clamp(1500, 6500) as f64;
    let g_scale = gamma.clamp(0.5, 1.5);
    if temp_k >= 6500 && (g_scale - 1.0).abs() < 1e-4 {
        return IDENTITY;
    }

    let (x, y) = cct_to_cie_xy(t);
    let (r, g, b) = cie_xy_to_linear_rgb(x, y);

    let (x65, y65) = cct_to_cie_xy(6500.0);
    let (r65, g65, b65) = cie_xy_to_linear_rgb(x65, y65);

    let rr = if r65 > 1e-6 { r / r65 } else { 1.0 };
    let gg = if g65 > 1e-6 { g / g65 } else { 1.0 };
    let bb = if b65 > 1e-6 { b / b65 } else { 1.0 };

    let max_c = rr.max(gg).max(bb).max(1e-6);
    let mut nr = (rr / max_c).clamp(0.0, 1.0);
    let mut ng = (gg / max_c).clamp(0.0, 1.0);
    let mut nb = (bb / max_c).clamp(0.0, 1.0);

    if (g_scale - 1.0).abs() >= 1e-4 {
        nr = (nr * g_scale).clamp(0.0, 2.0);
        ng = (ng * g_scale).clamp(0.0, 2.0);
        nb = (nb * g_scale).clamp(0.0, 2.0);
    }

    let sanitize = |v: f64| if v.is_finite() && v >= 0.0 { v } else { 0.0 };
    [
        sanitize(nr),
        0.0,
        0.0,
        0.0,
        sanitize(ng),
        0.0,
        0.0,
        0.0,
        sanitize(nb),
    ]
}

/// Returns the effective 3x3 CTM for the current active state.
/// When `active == false`, ALWAYS returns the exact `IDENTITY` matrix regardless of `temp_k`.
pub fn effective_matrix(active: bool, temp_k: u32, gamma: f64) -> [f64; 9] {
    if !active {
        IDENTITY
    } else {
        compute_ctm_matrix(temp_k, gamma)
    }
}

fn local_minutes_of_day() -> u32 {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as libc::time_t)
        .unwrap_or(0);
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe {
        libc::localtime_r(&secs, &mut tm);
    }
    (tm.tm_hour.clamp(0, 23) as u32) * 60 + (tm.tm_min.clamp(0, 59) as u32)
}

pub fn is_within_schedule(start_h: u32, start_m: u32, end_h: u32, end_m: u32, now_min: u32) -> bool {
    let start = (start_h % 24) * 60 + (start_m % 60);
    let end = (end_h % 24) * 60 + (end_m % 60);
    if start == end {
        return true;
    }
    if start < end {
        now_min >= start && now_min < end
    } else {
        now_min >= start || now_min < end
    }
}

struct WlCtmState {
    manager_name: Option<(u32, u32)>,
    manager: Option<HyprlandCtmControlManagerV1>,
    outputs: Vec<(u32, wl_output::WlOutput)>,
    blocked: bool,
}

impl Dispatch<wl_registry::WlRegistry, ()> for WlCtmState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            wl_registry::Event::Global {
                name,
                interface,
                version,
            } => {
                if interface == "hyprland_ctm_control_manager_v1" {
                    state.manager_name = Some((name, version.min(2)));
                } else if interface == "wl_output" {
                    let out = registry.bind::<wl_output::WlOutput, _, _>(
                        name,
                        version.min(4),
                        qh,
                        (),
                    );
                    state.outputs.push((name, out));
                }
            }
            wl_registry::Event::GlobalRemove { name } => {
                state.outputs.retain(|(n, _)| *n != name);
            }
            _ => {}
        }
    }
}

impl Dispatch<wl_output::WlOutput, ()> for WlCtmState {
    fn event(
        _: &mut Self,
        _: &wl_output::WlOutput,
        _: wl_output::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<HyprlandCtmControlManagerV1, ()> for WlCtmState {
    fn event(
        state: &mut Self,
        proxy: &HyprlandCtmControlManagerV1,
        event: hyprland_ctm_control_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if matches!(event, hyprland_ctm_control_manager_v1::Event::Blocked) {
            state.blocked = true;
            proxy.destroy();
            state.manager = None;
        }
    }
}

struct WlCtmClient {
    conn: Connection,
    queue: EventQueue<WlCtmState>,
    registry: wl_registry::WlRegistry,
    state: WlCtmState,
}

impl WlCtmClient {
    fn connect() -> Option<Self> {
        let conn = Connection::connect_to_env().ok()?;
        let display = conn.display();
        let mut queue = conn.new_event_queue::<WlCtmState>();
        let qh = queue.handle();
        let registry = display.get_registry(&qh, ());
        let mut state = WlCtmState {
            manager_name: None,
            manager: None,
            outputs: Vec::new(),
            blocked: false,
        };
        queue.roundtrip(&mut state).ok()?;
        Some(Self {
            conn,
            queue,
            registry,
            state,
        })
    }

    fn is_available(&self) -> bool {
        self.state.manager_name.is_some()
    }

    fn ensure_manager(&mut self) -> bool {
        if self.state.manager.is_some() {
            return !self.state.blocked;
        }
        let Some((name, ver)) = self.state.manager_name else {
            return false;
        };
        self.state.blocked = false;
        let qh = self.queue.handle();
        let mgr = self
            .registry
            .bind::<HyprlandCtmControlManagerV1, _, _>(name, ver, &qh, ());
        self.state.manager = Some(mgr);
        let _ = self.queue.roundtrip(&mut self.state);
        !self.state.blocked && self.state.manager.is_some()
    }

    fn release_manager(&mut self) {
        if let Some(mgr) = self.state.manager.take() {
            mgr.destroy();
            let _ = self.conn.flush();
            let _ = self.queue.roundtrip(&mut self.state);
        }
    }

    fn apply_matrix(&mut self, mat: Option<[f64; 9]>) -> Result<(), String> {
        // Refresh registry events (e.g. output hotplug)
        let _ = self.queue.dispatch_pending(&mut self.state);
        match mat {
            None => {
                // Unconditionally commit exact IDENTITY matrix on every output BEFORE
                // destroying the manager so Hyprland immediately repaints normal colors.
                if self.ensure_manager() {
                    if let Some(mgr) = self.state.manager.as_ref() {
                        for (_, out) in &self.state.outputs {
                            mgr.set_ctm_for_output(
                                out,
                                IDENTITY[0],
                                IDENTITY[1],
                                IDENTITY[2],
                                IDENTITY[3],
                                IDENTITY[4],
                                IDENTITY[5],
                                IDENTITY[6],
                                IDENTITY[7],
                                IDENTITY[8],
                            );
                        }
                        mgr.commit();
                        let _ = self.conn.flush();
                        let _ = self.queue.roundtrip(&mut self.state);
                    }
                }
                self.release_manager();
                Ok(())
            }
            Some(m) => {
                if !self.ensure_manager() {
                    if self.state.blocked {
                        return Err("CTM blocked by another client (e.g. hyprsunset)".to_string());
                    }
                    return Err("hyprland-ctm-control-v1 unavailable".to_string());
                }
                let Some(mgr) = self.state.manager.as_ref() else {
                    return Err("CTM manager unavailable".to_string());
                };
                for (_, out) in &self.state.outputs {
                    mgr.set_ctm_for_output(
                        out, m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8],
                    );
                }
                mgr.commit();
                let _ = self.conn.flush();
                let _ = self.queue.roundtrip(&mut self.state);
                if self.state.blocked {
                    return Err("CTM blocked by another client (e.g. hyprsunset)".to_string());
                }
                Ok(())
            }
        }
    }
}

enum CtmMsg {
    Patch(NightLightPatch, mpsc::Sender<Result<NightLightState, String>>),
    Get(mpsc::Sender<NightLightState>),
}

#[derive(Clone)]
pub struct NightLightController {
    tx: mpsc::Sender<CtmMsg>,
    cached: Arc<Mutex<NightLightState>>,
}

impl NightLightController {
    pub fn start<F>(on_change: F) -> Self
    where
        F: Fn(NightLightState) + Send + Sync + 'static,
    {
        let (tx, rx) = mpsc::channel::<CtmMsg>();
        let cached = Arc::new(Mutex::new(NightLightState::default()));
        let cached_bg = Arc::clone(&cached);
        let on_change = Arc::new(on_change);

        thread::Builder::new()
            .name("qsua-ctm".to_string())
            .spawn(move || {
                let mut wl = WlCtmClient::connect();
                let mut st = NightLightState {
                    available: wl.as_ref().map(|c| c.is_available()).unwrap_or(false),
                    ..Default::default()
                };
                if let Ok(mut g) = cached_bg.lock() {
                    *g = st.clone();
                }

                let mut fullscreen_now = false;

                let recompute_and_apply =
                    |wl: &mut Option<WlCtmClient>, st: &mut NightLightState, fs_now: bool| -> Result<(), String> {
                        if wl.is_none() {
                            *wl = WlCtmClient::connect();
                        }
                        st.available = wl.as_ref().map(|c| c.is_available()).unwrap_or(false);

                        let sched_ok = if st.schedule_enabled {
                            is_within_schedule(
                                st.start_hour,
                                st.start_minute,
                                st.end_hour,
                                st.end_minute,
                                local_minutes_of_day(),
                            )
                        } else {
                            true
                        };
                        let paused = st.pause_on_fullscreen && fs_now;
                        st.paused_by_fullscreen = paused;
                        let should_be_active = st.enabled && sched_ok && !paused;
                        st.active_now = should_be_active;

                        let Some(client) = wl.as_mut() else {
                            return if should_be_active {
                                Err("Wayland display unavailable".to_string())
                            } else {
                                Ok(())
                            };
                        };

                        let res = if should_be_active {
                            let mat = effective_matrix(true, st.temperature, st.gamma);
                            client.apply_matrix(Some(mat))
                        } else {
                            client.apply_matrix(None)
                        };
                        st.blocked = client.state.blocked;
                        if st.blocked {
                            st.active_now = false;
                        }
                        res
                    };

                loop {
                    let msg = if st.enabled && st.schedule_enabled {
                        match rx.recv_timeout(Duration::from_secs(30)) {
                            Ok(m) => Some(m),
                            Err(mpsc::RecvTimeoutError::Timeout) => {
                                let prev = st.clone();
                                let _ = recompute_and_apply(&mut wl, &mut st, fullscreen_now);
                                if st != prev {
                                    if let Ok(mut g) = cached_bg.lock() {
                                        *g = st.clone();
                                    }
                                    on_change(st.clone());
                                }
                                continue;
                            }
                            Err(mpsc::RecvTimeoutError::Disconnected) => break,
                        }
                    } else {
                        match rx.recv() {
                            Ok(m) => Some(m),
                            Err(_) => break,
                        }
                    };

                    match msg {
                        Some(CtmMsg::Get(reply)) => {
                            let _ = reply.send(st.clone());
                        }
                        Some(CtmMsg::Patch(patch, reply)) => {
                            if let Some(v) = patch.enabled {
                                st.enabled = v;
                            }
                            if let Some(v) = patch.temperature {
                                st.temperature = v.clamp(1500, 6500);
                            }
                            if let Some(v) = patch.gamma {
                                st.gamma = v.clamp(0.5, 1.5);
                            }
                            if let Some(v) = patch.schedule_enabled {
                                st.schedule_enabled = v;
                            }
                            if let Some(v) = patch.start_hour {
                                st.start_hour = v.min(23);
                            }
                            if let Some(v) = patch.start_minute {
                                st.start_minute = v.min(59);
                            }
                            if let Some(v) = patch.end_hour {
                                st.end_hour = v.min(23);
                            }
                            if let Some(v) = patch.end_minute {
                                st.end_minute = v.min(59);
                            }
                            if let Some(v) = patch.pause_on_fullscreen {
                                st.pause_on_fullscreen = v;
                            }
                            if let Some(v) = patch.fullscreen_active {
                                fullscreen_now = v;
                            }

                            let res = recompute_and_apply(&mut wl, &mut st, fullscreen_now);
                            if let Ok(mut g) = cached_bg.lock() {
                                *g = st.clone();
                            }
                            on_change(st.clone());
                            let _ = reply.send(res.map(|_| st.clone()));
                        }
                        None => {}
                    }
                }
            })
            .ok();

        Self { tx, cached }
    }

    pub fn get(&self) -> NightLightState {
        let (rtx, rrx) = mpsc::channel();
        if self.tx.send(CtmMsg::Get(rtx)).is_ok() {
            if let Ok(st) = rrx.recv_timeout(Duration::from_secs(2)) {
                return st;
            }
        }
        self.cached.lock().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn set(&self, patch: NightLightPatch) -> Result<NightLightState, String> {
        let (rtx, rrx) = mpsc::channel();
        self.tx
            .send(CtmMsg::Patch(patch, rtx))
            .map_err(|_| "CTM worker stopped".to_string())?;
        rrx.recv_timeout(Duration::from_secs(3))
            .map_err(|_| "CTM apply timeout".to_string())?
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ctm_matrix_6500k_is_identity() {
        let m = compute_ctm_matrix(6500, 1.0);
        let id = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        for i in 0..9 {
            assert!((m[i] - id[i]).abs() < 1e-6, "idx {i}: got {}", m[i]);
        }
    }

    #[test]
    fn ctm_matrix_3400k_is_warm_and_non_negative() {
        let m = compute_ctm_matrix(3400, 1.0);
        for (i, v) in m.iter().enumerate() {
            assert!(v.is_finite() && *v >= 0.0, "invalid entry {i}: {v}");
        }
        let r = m[0];
        let g = m[4];
        let b = m[8];
        assert!(r > g && g > b, "expected r > g > b at 3400K, got ({r}, {g}, {b})");
        assert!((r - 1.0).abs() < 1e-3);
        assert!(b < 0.7 && b > 0.15, "unexpected blue channel {b}");
    }

    #[test]
    fn ctm_matrix_extreme_temps_are_safe() {
        for temp in [1500u32, 2000, 2700, 4500, 6500] {
            let m = compute_ctm_matrix(temp, 1.0);
            for v in m {
                assert!(v.is_finite() && v >= 0.0);
            }
        }
    }

    #[test]
    fn effective_matrix_disabled_is_identity() {
        assert_eq!(effective_matrix(false, 3400, 1.0), IDENTITY);
        assert_eq!(effective_matrix(false, 2000, 0.8), IDENTITY);
        assert_ne!(effective_matrix(true, 3400, 1.0), IDENTITY);
    }

    #[test]
    fn schedule_handles_overnight_window() {
        assert!(is_within_schedule(21, 0, 7, 0, 22 * 60));
        assert!(is_within_schedule(21, 0, 7, 0, 3 * 60));
        assert!(!is_within_schedule(21, 0, 7, 0, 14 * 60));
    }
}
