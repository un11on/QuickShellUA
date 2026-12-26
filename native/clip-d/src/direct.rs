//! Self-contained Wayland clipboard fallback.
//!
//! When neither the unified `qsua daemon` clip service nor a legacy
//! `qsua-clip.sock` daemon is reachable, `shot-ctl` still needs to put a PNG
//! into the Wayland clipboard. This module forks a tiny detached owner process
//! that advertises an `ext_data_control_v1` / `zwlr_data_control_v1` selection
//! and keeps serving the bytes until another client takes the selection (or a
//! safety timeout expires).

use std::ffi::CString;
use std::fs::{self, File};
use std::io::Write;
use std::os::fd::{AsRawFd, OwnedFd, RawFd};
use std::time::{Duration, Instant};
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, QueueHandle};
use wayland_protocols::ext::data_control::v1::client::{
    ext_data_control_device_v1::{self, ExtDataControlDeviceV1},
    ext_data_control_manager_v1::{self, ExtDataControlManagerV1},
    ext_data_control_offer_v1::{self, ExtDataControlOfferV1},
    ext_data_control_source_v1::{self, ExtDataControlSourceV1},
};
use wayland_protocols_wlr::data_control::v1::client::{
    zwlr_data_control_device_v1::{self, ZwlrDataControlDeviceV1},
    zwlr_data_control_manager_v1::{self, ZwlrDataControlManagerV1},
    zwlr_data_control_offer_v1::{self, ZwlrDataControlOfferV1},
    zwlr_data_control_source_v1::{self, ZwlrDataControlSourceV1},
};

/// How long an idle clipboard owner stays alive without being replaced.
const OWNER_MAX_LIFETIME: Duration = Duration::from_secs(600);

struct OwnerState {
    seat: Option<wl_seat::WlSeat>,
    ext_mgr: Option<ExtDataControlManagerV1>,
    wlr_mgr: Option<ZwlrDataControlManagerV1>,
    bytes: Vec<u8>,
    cancelled: bool,
}

impl Dispatch<wl_registry::WlRegistry, ()> for OwnerState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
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
                "wl_seat" if state.seat.is_none() => {
                    state.seat =
                        Some(registry.bind::<wl_seat::WlSeat, _, _>(name, version.min(5), qh, ()));
                }
                "ext_data_control_manager_v1" if state.ext_mgr.is_none() => {
                    state.ext_mgr = Some(registry.bind::<ExtDataControlManagerV1, _, _>(
                        name,
                        version.min(1),
                        qh,
                        (),
                    ));
                }
                "zwlr_data_control_manager_v1" if state.wlr_mgr.is_none() => {
                    state.wlr_mgr = Some(registry.bind::<ZwlrDataControlManagerV1, _, _>(
                        name,
                        version.min(2),
                        qh,
                        (),
                    ));
                }
                _ => {}
            }
        }
    }
}

impl Dispatch<wl_seat::WlSeat, ()> for OwnerState {
    fn event(
        _: &mut Self,
        _: &wl_seat::WlSeat,
        _: wl_seat::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ExtDataControlManagerV1, ()> for OwnerState {
    fn event(
        _: &mut Self,
        _: &ExtDataControlManagerV1,
        _: ext_data_control_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ExtDataControlDeviceV1, ()> for OwnerState {
    fn event(
        state: &mut Self,
        _: &ExtDataControlDeviceV1,
        event: ext_data_control_device_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let ext_data_control_device_v1::Event::Selection { id: None } = event {
            // Some compositors report an empty selection; keep owning ours.
            let _ = state;
        }
    }

    wayland_client::event_created_child!(OwnerState, ExtDataControlDeviceV1, [
        ext_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (ExtDataControlOfferV1, ()),
    ]);
}

impl Dispatch<ExtDataControlOfferV1, ()> for OwnerState {
    fn event(
        _: &mut Self,
        _: &ExtDataControlOfferV1,
        _: ext_data_control_offer_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ExtDataControlSourceV1, ()> for OwnerState {
    fn event(
        state: &mut Self,
        _: &ExtDataControlSourceV1,
        event: ext_data_control_source_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_data_control_source_v1::Event::Send { fd, .. } => {
                send_bytes(fd, state.bytes.clone());
            }
            ext_data_control_source_v1::Event::Cancelled => {
                state.cancelled = true;
            }
            _ => {}
        }
    }
}

impl Dispatch<ZwlrDataControlManagerV1, ()> for OwnerState {
    fn event(
        _: &mut Self,
        _: &ZwlrDataControlManagerV1,
        _: zwlr_data_control_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrDataControlDeviceV1, ()> for OwnerState {
    fn event(
        _: &mut Self,
        _: &ZwlrDataControlDeviceV1,
        _: zwlr_data_control_device_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }

    wayland_client::event_created_child!(OwnerState, ZwlrDataControlDeviceV1, [
        zwlr_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (ZwlrDataControlOfferV1, ()),
    ]);
}

impl Dispatch<ZwlrDataControlOfferV1, ()> for OwnerState {
    fn event(
        _: &mut Self,
        _: &ZwlrDataControlOfferV1,
        _: zwlr_data_control_offer_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrDataControlSourceV1, ()> for OwnerState {
    fn event(
        state: &mut Self,
        _: &ZwlrDataControlSourceV1,
        event: zwlr_data_control_source_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_source_v1::Event::Send { fd, .. } => {
                send_bytes(fd, state.bytes.clone());
            }
            zwlr_data_control_source_v1::Event::Cancelled => {
                state.cancelled = true;
            }
            _ => {}
        }
    }
}

fn send_bytes(fd: OwnedFd, bytes: Vec<u8>) {
    // Never block the Wayland dispatch loop on a slow paste client.
    std::thread::spawn(move || {
        let mut file = File::from(fd);
        let _ = file.write_all(&bytes);
        let _ = file.flush();
    });
}

fn notify_and_close(fd: RawFd, msg: &[u8]) {
    if fd < 0 {
        return;
    }
    let mut off = 0usize;
    while off < msg.len() {
        let n = unsafe {
            libc::write(
                fd,
                msg[off..].as_ptr() as *const libc::c_void,
                msg.len() - off,
            )
        };
        if n <= 0 {
            break;
        }
        off += n as usize;
    }
    unsafe {
        libc::close(fd);
    }
}

fn create_pipe() -> Result<(RawFd, RawFd), String> {
    let mut fds = [0 as RawFd; 2];
    let rc = unsafe { libc::pipe(fds.as_mut_ptr()) };
    if rc != 0 {
        return Err(format!(
            "pipe failed: {}",
            std::io::Error::last_os_error()
        ));
    }
    Ok((fds[0], fds[1]))
}

fn redirect_stdio_to_devnull() {
    let path = CString::new("/dev/null").unwrap();
    let fd = unsafe { libc::open(path.as_ptr(), libc::O_RDWR) };
    if fd >= 0 {
        unsafe {
            libc::dup2(fd, 0);
            libc::dup2(fd, 1);
            libc::dup2(fd, 2);
            if fd > 2 {
                libc::close(fd);
            }
        }
    }
}

fn run_owner(mimes: &[String], bytes: Vec<u8>, notify_fd: RawFd) -> Result<(), String> {
    let conn =
        Connection::connect_to_env().map_err(|e| format!("Wayland connect failed: {e}"))?;
    let mut queue = conn.new_event_queue::<OwnerState>();
    let qh = queue.handle();
    let _registry = conn.display().get_registry(&qh, ());

    let mut state = OwnerState {
        seat: None,
        ext_mgr: None,
        wlr_mgr: None,
        bytes,
        cancelled: false,
    };

    queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland registry roundtrip failed: {e}"))?;

    let seat = state
        .seat
        .clone()
        .ok_or_else(|| "compositor advertises no wl_seat".to_string())?;

    // Keep source and device proxies alive for the lifetime of the owner.
    let mut _ext_device = None;
    let mut _ext_source = None;
    let mut _wlr_device = None;
    let mut _wlr_source = None;

    if let Some(mgr) = state.ext_mgr.clone() {
        let dev = mgr.get_data_device(&seat, &qh, ());
        let src = mgr.create_data_source(&qh, ());
        for m in mimes {
            src.offer(m.clone());
        }
        dev.set_selection(Some(&src));
        _ext_device = Some(dev);
        _ext_source = Some(src);
    } else if let Some(mgr) = state.wlr_mgr.clone() {
        let dev = mgr.get_data_device(&seat, &qh, ());
        let src = mgr.create_data_source(&qh, ());
        for m in mimes {
            src.offer(m.clone());
        }
        dev.set_selection(Some(&src));
        _wlr_device = Some(dev);
        _wlr_source = Some(src);
    } else {
        return Err(
            "compositor supports neither ext_data_control_manager_v1 nor zwlr_data_control_manager_v1"
                .to_string(),
        );
    }

    conn.flush()
        .map_err(|e| format!("Wayland flush failed: {e}"))?;
    queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland selection roundtrip failed: {e}"))?;
    conn.flush()
        .map_err(|e| format!("Wayland flush failed: {e}"))?;

    notify_and_close(notify_fd, b"OK\n");

    let deadline = Instant::now() + OWNER_MAX_LIFETIME;
    while !state.cancelled {
        let now = Instant::now();
        if now >= deadline {
            break;
        }
        let remaining_ms = (deadline - now).as_millis().min(i32::MAX as u128) as i32;
        if let Some(guard) = queue.prepare_read() {
            let fd = guard.connection_fd().as_raw_fd();
            let mut pfd = libc::pollfd {
                fd,
                events: libc::POLLIN,
                revents: 0,
            };
            let rc = unsafe { libc::poll(&mut pfd, 1, remaining_ms) };
            if rc > 0 {
                if (pfd.revents & (libc::POLLERR | libc::POLLHUP)) != 0
                    && (pfd.revents & libc::POLLIN) == 0
                {
                    break;
                }
                if (pfd.revents & libc::POLLIN) != 0 {
                    if guard.read().is_err() {
                        break;
                    }
                    if queue.dispatch_pending(&mut state).is_err() {
                        break;
                    }
                    let _ = conn.flush();
                } else {
                    drop(guard);
                }
            } else if rc == 0 {
                drop(guard);
                break;
            } else {
                drop(guard);
                if std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
                    continue;
                }
                break;
            }
        } else if queue.dispatch_pending(&mut state).is_err() {
            break;
        }
    }

    drop(_ext_device);
    drop(_ext_source);
    drop(_wlr_device);
    drop(_wlr_source);
    Ok(())
}

fn spawn_owner(mimes: &[String], bytes: Vec<u8>) -> Result<(), String> {
    if std::env::var("WAYLAND_DISPLAY")
        .map(|v| v.trim().is_empty())
        .unwrap_or(true)
    {
        return Err("WAYLAND_DISPLAY is not set".to_string());
    }
    let (read_fd, write_fd) = create_pipe()?;
    let pid = unsafe { libc::fork() };
    if pid < 0 {
        unsafe {
            libc::close(read_fd);
            libc::close(write_fd);
        }
        return Err(format!(
            "fork failed: {}",
            std::io::Error::last_os_error()
        ));
    }
    if pid == 0 {
        // First child: detach from the session and fork the long-lived owner.
        unsafe {
            libc::close(read_fd);
            libc::setsid();
        }
        let pid2 = unsafe { libc::fork() };
        if pid2 < 0 {
            notify_and_close(write_fd, b"ERR:second fork failed\n");
            unsafe { libc::_exit(1) };
        }
        if pid2 > 0 {
            unsafe { libc::_exit(0) };
        }
        // Grandchild: own the clipboard until replaced.
        redirect_stdio_to_devnull();
        if let Err(e) = run_owner(mimes, bytes, write_fd) {
            let msg = format!("ERR:{e}\n");
            notify_and_close(write_fd, msg.as_bytes());
        }
        unsafe { libc::_exit(0) };
    }

    // Parent: reap the intermediate child and wait for the owner's readiness line.
    unsafe {
        libc::close(write_fd);
    }
    let mut status = 0;
    unsafe {
        libc::waitpid(pid, &mut status, 0);
    }
    let mut buf = [0u8; 512];
    let mut collected = Vec::new();
    loop {
        let n = unsafe {
            libc::read(
                read_fd,
                buf.as_mut_ptr() as *mut libc::c_void,
                buf.len(),
            )
        };
        if n > 0 {
            collected.extend_from_slice(&buf[..n as usize]);
            if collected.contains(&b'\n') || collected.len() >= buf.len() {
                break;
            }
        } else if n == 0 {
            break;
        } else {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
    }
    unsafe {
        libc::close(read_fd);
    }
    let text = String::from_utf8_lossy(&collected);
    let trimmed = text.trim();
    if trimmed == "OK" {
        Ok(())
    } else if let Some(rest) = trimmed.strip_prefix("ERR:") {
        Err(rest.to_string())
    } else if trimmed.is_empty() {
        Err("clipboard owner exited before becoming ready".to_string())
    } else {
        Err(trimmed.to_string())
    }
}

/// Copy an image file directly into the Wayland clipboard via data-control.
pub fn copy_image_direct(path: &str, mime: &str) -> Result<(), String> {
    let bytes = fs::read(path).map_err(|e| format!("read {path}: {e}"))?;
    if bytes.is_empty() {
        return Err(format!("empty image file: {path}"));
    }
    let mime = if mime.trim().is_empty() {
        "image/png"
    } else {
        mime.trim()
    };
    spawn_owner(&[mime.to_string()], bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_missing_and_empty_images() {
        assert!(copy_image_direct("/definitely/not/here/qsua-shot.png", "image/png").is_err());
    }
}
