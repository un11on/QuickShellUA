use crate::store::{
    has_password_manager_hint, is_secret_hint_payload, select_best_mime, ClipEntry, ClipStore,
    MAX_PAYLOAD_BYTES, PASSWORD_HINT_MIME,
};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};
use wayland_client::backend::ObjectId;
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, EventQueue, Proxy, QueueHandle};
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

pub fn socket_path() -> PathBuf {
    if let Ok(rt) = std::env::var("XDG_RUNTIME_DIR") {
        if !rt.trim().is_empty() {
            return PathBuf::from(rt).join("qsua-clip.sock");
        }
    }
    let uid = unsafe { libc::getuid() };
    PathBuf::from(format!("/tmp/qsua-clip-{uid}.sock"))
}

/// Path of the unified `qsua daemon` multiplexed socket.
pub fn daemon_socket_path() -> PathBuf {
    if let Ok(rt) = std::env::var("XDG_RUNTIME_DIR") {
        if !rt.trim().is_empty() {
            return PathBuf::from(rt).join("qsua").join("daemon.sock");
        }
    }
    let uid = unsafe { libc::getuid() };
    PathBuf::from(format!("/run/user/{uid}/qsua/daemon.sock"))
}

fn unique_req_id() -> String {
    static SEQ: AtomicU64 = AtomicU64::new(1);
    let n = SEQ.fetch_add(1, Ordering::Relaxed);
    let ts = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("clip-{}-{ts}-{n}", std::process::id())
}

fn socket_identity(path: &Path) -> Option<(u64, u64)> {
    fs::metadata(path).ok().map(|m| (m.dev(), m.ino()))
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IpcRequest {
    pub cmd: String,
    #[serde(default)]
    pub id: String,
    /// Optional correlation id for embedded/daemon replies (`reqId` in JSON).
    #[serde(default)]
    pub req_id: String,
    #[serde(default)]
    pub mime: String,
    #[serde(default)]
    pub text: Option<String>,
    #[serde(default)]
    pub path: Option<String>,
    #[serde(default)]
    pub limit: Option<usize>,
    #[serde(default)]
    pub query: Option<String>,
    #[serde(default)]
    pub all: Option<bool>,
}

#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct IpcResponse {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub protocol: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub socket: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub total: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pinned: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub entry: Option<ClipEntry>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub items: Option<Vec<ClipEntry>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
}

impl IpcResponse {
    fn err(msg: impl Into<String>) -> Self {
        Self {
            ok: false,
            error: Some(msg.into()),
            ..Self::default()
        }
    }
}

enum ActiveBackend {
    Ext {
        manager: ExtDataControlManagerV1,
        device: ExtDataControlDeviceV1,
    },
    Wlr {
        manager: ZwlrDataControlManagerV1,
        device: ZwlrDataControlDeviceV1,
    },
}

enum OfferHandle {
    Ext(ExtDataControlOfferV1),
    Wlr(ZwlrDataControlOfferV1),
}

impl OfferHandle {
    fn receive(&self, mime: String, fd: &OwnedFd) {
        match self {
            Self::Ext(o) => o.receive(mime, fd.as_fd()),
            Self::Wlr(o) => o.receive(mime, fd.as_fd()),
        }
    }

    fn destroy(self) {
        match self {
            Self::Ext(o) => o.destroy(),
            Self::Wlr(o) => o.destroy(),
        }
    }
}

enum SourceHandle {
    Ext(ExtDataControlSourceV1),
    Wlr(ZwlrDataControlSourceV1),
}

impl SourceHandle {
    fn destroy(self) {
        match self {
            Self::Ext(s) => s.destroy(),
            Self::Wlr(s) => s.destroy(),
        }
    }
}

struct OwnedSelection {
    _source: SourceHandle,
    bytes: Vec<u8>,
}

enum IncomingEvent {
    OfferRead {
        mime: String,
        bytes: Vec<u8>,
    },
    StdinCmd(String),
    StdinClosed,
}

struct WaylandState {
    seat: Option<wl_seat::WlSeat>,
    ext_mgr: Option<ExtDataControlManagerV1>,
    wlr_mgr: Option<ZwlrDataControlManagerV1>,
    backend: Option<ActiveBackend>,
    protocol_name: &'static str,

    /// Pending MIME types advertised by each live offer, keyed by ObjectId.
    offer_mimes: HashMap<ObjectId, Vec<String>>,
    /// Keep the currently-reading offer alive until next selection arrives.
    current_offer: Option<OfferHandle>,

    /// Selections we currently own (Wayland DataSource).
    owned_sources: HashMap<ObjectId, OwnedSelection>,
    /// Set when we call `set_selection`, cleared on next selection echo or `Cancelled`.
    expect_self_selection: bool,

    /// Channel to receive async offer pipe reads.
    tx: Sender<IncomingEvent>,
    wake_fd: RawFd,
}

impl WaylandState {
    fn handle_selection(&mut self, offer_id: Option<ObjectId>, offer: Option<OfferHandle>) {
        // Drop previous offer object cleanly
        if let Some(prev) = self.current_offer.take() {
            prev.destroy();
        }

        let (Some(oid), Some(handle)) = (offer_id, offer) else {
            return;
        };

        let mimes = self.offer_mimes.remove(&oid).unwrap_or_default();

        // Skip self-selection echo right after our own `set_selection`
        if self.expect_self_selection && !self.owned_sources.is_empty() {
            self.expect_self_selection = false;
            handle.destroy();
            return;
        }
        self.expect_self_selection = false;

        let Some((best_mime, _is_image)) = select_best_mime(&mimes) else {
            handle.destroy();
            return;
        };

        // Check KDE password-manager secret hint if advertised
        let hint_rx = if has_password_manager_hint(&mimes) {
            create_pipe().ok().map(|(r, w)| {
                handle.receive(PASSWORD_HINT_MIME.to_string(), &w);
                drop(w);
                r
            })
        } else {
            None
        };

        let Ok((read_fd, write_fd)) = create_pipe() else {
            handle.destroy();
            return;
        };
        handle.receive(best_mime.clone(), &write_fd);
        drop(write_fd);

        // Keep offer alive until next selection so compositor finishes writing
        self.current_offer = Some(handle);

        let tx = self.tx.clone();
        let wake_fd = self.wake_fd;
        thread::spawn(move || {
            if let Some(h_fd) = hint_rx {
                let hint_bytes = read_fd_bounded(h_fd, 128, Duration::from_millis(250));
                if is_secret_hint_payload(hint_bytes.as_deref()) {
                    // Secret password from password manager — discard payload!
                    drop(read_fd);
                    return;
                }
            }
            if let Some(bytes) = read_fd_bounded(
                read_fd,
                MAX_PAYLOAD_BYTES + 1,
                Duration::from_millis(2500),
            ) {
                if !bytes.is_empty() && bytes.len() <= MAX_PAYLOAD_BYTES {
                    let _ = tx.send(IncomingEvent::OfferRead {
                        mime: best_mime,
                        bytes,
                    });
                    let b = [1u8];
                    unsafe {
                        libc::write(wake_fd, b.as_ptr() as *const libc::c_void, 1);
                    }
                }
            }
        });
    }

    fn handle_source_send(&self, oid: &ObjectId, fd: OwnedFd) {
        let Some(sel) = self.owned_sources.get(oid) else {
            return;
        };
        let bytes = sel.bytes.clone();
        if bytes.len() <= 65536 {
            let mut file = unsafe { fs::File::from_raw_fd(fd.into_raw_fd()) };
            let _ = file.write_all(&bytes);
        } else {
            thread::spawn(move || {
                let mut file = unsafe { fs::File::from_raw_fd(fd.into_raw_fd()) };
                let _ = file.write_all(&bytes);
            });
        }
    }

    fn handle_source_cancelled(&mut self, oid: &ObjectId) {
        self.expect_self_selection = false;
        if let Some(sel) = self.owned_sources.remove(oid) {
            sel._source.destroy();
        }
    }

    fn set_selection(
        &mut self,
        qh: &QueueHandle<WaylandState>,
        mime: &str,
        bytes: Vec<u8>,
    ) -> Result<(), String> {
        let mimes: Vec<&str> = if mime.to_ascii_lowercase().starts_with("image/") {
            vec![mime]
        } else {
            vec![
                "text/plain;charset=utf-8",
                "text/plain",
                "UTF8_STRING",
                "STRING",
            ]
        };

        let Some(ref backend) = self.backend else {
            return Err("no Wayland data_control backend active".to_string());
        };

        match backend {
            ActiveBackend::Ext { manager, device } => {
                let src = manager.create_data_source(qh, ());
                for m in mimes {
                    src.offer(m.to_string());
                }
                let oid = src.id();
                self.owned_sources.insert(
                    oid,
                    OwnedSelection {
                        _source: SourceHandle::Ext(src.clone()),
                        bytes,
                    },
                );
                self.expect_self_selection = true;
                device.set_selection(Some(&src));
            }
            ActiveBackend::Wlr { manager, device } => {
                let src = manager.create_data_source(qh, ());
                for m in mimes {
                    src.offer(m.to_string());
                }
                let oid = src.id();
                self.owned_sources.insert(
                    oid,
                    OwnedSelection {
                        _source: SourceHandle::Wlr(src.clone()),
                        bytes,
                    },
                );
                self.expect_self_selection = true;
                device.set_selection(Some(&src));
            }
        }
        Ok(())
    }
}

trait IntoRawFdCompat {
    fn into_raw_fd(self) -> RawFd;
}
impl IntoRawFdCompat for OwnedFd {
    fn into_raw_fd(self) -> RawFd {
        std::os::fd::IntoRawFd::into_raw_fd(self)
    }
}

fn create_pipe() -> io::Result<(OwnedFd, OwnedFd)> {
    let mut fds = [0 as RawFd; 2];
    let rc = unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) };
    if rc != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) })
}

fn create_nonblock_pipe() -> io::Result<(OwnedFd, OwnedFd)> {
    let mut fds = [0 as RawFd; 2];
    let rc = unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK) };
    if rc != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) })
}

fn read_fd_bounded(fd: OwnedFd, max_bytes: usize, timeout: Duration) -> Option<Vec<u8>> {
    let raw = fd.as_raw_fd();
    unsafe {
        let flags = libc::fcntl(raw, libc::F_GETFL);
        if flags >= 0 {
            libc::fcntl(raw, libc::F_SETFL, flags | libc::O_NONBLOCK);
        }
    }
    let deadline = Instant::now() + timeout;
    let mut out = Vec::new();
    let mut buf = [0u8; 16384];
    let mut file = unsafe { fs::File::from_raw_fd(fd.into_raw_fd()) };

    loop {
        let now = Instant::now();
        if now >= deadline {
            break;
        }
        let rem_ms = (deadline - now).as_millis().min(i32::MAX as u128) as i32;
        let mut pfd = libc::pollfd {
            fd: file.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        let prc = unsafe { libc::poll(&mut pfd, 1, rem_ms) };
        if prc <= 0 {
            if prc < 0 && io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
        match file.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => {
                out.extend_from_slice(&buf[..n]);
                if out.len() >= max_bytes {
                    break;
                }
            }
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => continue,
            Err(_) => break,
        }
    }
    Some(out)
}

// ---- Wayland Dispatch Implementations ----

impl Dispatch<wl_registry::WlRegistry, ()> for WaylandState {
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
                    let s = registry.bind::<wl_seat::WlSeat, _, _>(name, version.min(5), qh, ());
                    state.seat = Some(s);
                }
                "ext_data_control_manager_v1" if state.ext_mgr.is_none() => {
                    let m = registry.bind::<ExtDataControlManagerV1, _, _>(
                        name,
                        version.min(1),
                        qh,
                        (),
                    );
                    state.ext_mgr = Some(m);
                }
                "zwlr_data_control_manager_v1" if state.wlr_mgr.is_none() => {
                    let m = registry.bind::<ZwlrDataControlManagerV1, _, _>(
                        name,
                        version.min(2),
                        qh,
                        (),
                    );
                    state.wlr_mgr = Some(m);
                }
                _ => {}
            }
        }
    }
}

impl Dispatch<wl_seat::WlSeat, ()> for WaylandState {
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

impl Dispatch<ExtDataControlManagerV1, ()> for WaylandState {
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

impl Dispatch<ExtDataControlDeviceV1, ()> for WaylandState {
    fn event(
        state: &mut Self,
        _: &ExtDataControlDeviceV1,
        event: ext_data_control_device_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_data_control_device_v1::Event::DataOffer { id } => {
                state.offer_mimes.insert(id.id(), Vec::new());
            }
            ext_data_control_device_v1::Event::Selection { id } => {
                let oid = id.as_ref().map(|o| o.id());
                let handle = id.map(OfferHandle::Ext);
                state.handle_selection(oid, handle);
            }
            ext_data_control_device_v1::Event::PrimarySelection { id: Some(o) } => {
                state.offer_mimes.remove(&o.id());
                o.destroy();
            }
            _ => {}
        }
    }

    wayland_client::event_created_child!(WaylandState, ExtDataControlDeviceV1, [
        ext_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (ExtDataControlOfferV1, ()),
    ]);
}

impl Dispatch<ExtDataControlOfferV1, ()> for WaylandState {
    fn event(
        state: &mut Self,
        proxy: &ExtDataControlOfferV1,
        event: ext_data_control_offer_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let ext_data_control_offer_v1::Event::Offer { mime_type } = event {
            state
                .offer_mimes
                .entry(proxy.id())
                .or_default()
                .push(mime_type);
        }
    }
}

impl Dispatch<ExtDataControlSourceV1, ()> for WaylandState {
    fn event(
        state: &mut Self,
        proxy: &ExtDataControlSourceV1,
        event: ext_data_control_source_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_data_control_source_v1::Event::Send { fd, .. } => {
                state.handle_source_send(&proxy.id(), fd);
            }
            ext_data_control_source_v1::Event::Cancelled => {
                state.handle_source_cancelled(&proxy.id());
            }
            _ => {}
        }
    }
}

impl Dispatch<ZwlrDataControlManagerV1, ()> for WaylandState {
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

impl Dispatch<ZwlrDataControlDeviceV1, ()> for WaylandState {
    fn event(
        state: &mut Self,
        _: &ZwlrDataControlDeviceV1,
        event: zwlr_data_control_device_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_device_v1::Event::DataOffer { id } => {
                state.offer_mimes.insert(id.id(), Vec::new());
            }
            zwlr_data_control_device_v1::Event::Selection { id } => {
                let oid = id.as_ref().map(|o| o.id());
                let handle = id.map(OfferHandle::Wlr);
                state.handle_selection(oid, handle);
            }
            zwlr_data_control_device_v1::Event::PrimarySelection { id: Some(o) } => {
                state.offer_mimes.remove(&o.id());
                o.destroy();
            }
            _ => {}
        }
    }

    wayland_client::event_created_child!(WaylandState, ZwlrDataControlDeviceV1, [
        zwlr_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (ZwlrDataControlOfferV1, ()),
    ]);
}

impl Dispatch<ZwlrDataControlOfferV1, ()> for WaylandState {
    fn event(
        state: &mut Self,
        proxy: &ZwlrDataControlOfferV1,
        event: zwlr_data_control_offer_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let zwlr_data_control_offer_v1::Event::Offer { mime_type } = event {
            state
                .offer_mimes
                .entry(proxy.id())
                .or_default()
                .push(mime_type);
        }
    }
}

impl Dispatch<ZwlrDataControlSourceV1, ()> for WaylandState {
    fn event(
        state: &mut Self,
        proxy: &ZwlrDataControlSourceV1,
        event: zwlr_data_control_source_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_source_v1::Event::Send { fd, .. } => {
                state.handle_source_send(&proxy.id(), fd);
            }
            zwlr_data_control_source_v1::Event::Cancelled => {
                state.handle_source_cancelled(&proxy.id());
            }
            _ => {}
        }
    }
}

fn emit_push(emit: &dyn Fn(String), ev_type: &str, protocol: &str, sock: &str, store: &ClipStore) {
    let payload = serde_json::json!({
        "type": ev_type,
        "protocol": protocol,
        "socket": sock,
        "total": store.entries().len(),
        "items": store.entries(),
    });
    emit(payload.to_string());
}

fn handle_ipc_request(
    req: IpcRequest,
    store: &mut ClipStore,
    state: &mut WaylandState,
    qh: &QueueHandle<WaylandState>,
    sock_str: &str,
) -> (IpcResponse, bool) {
    match req.cmd.as_str() {
        "status" => (
            IpcResponse {
                ok: true,
                error: None,
                protocol: Some(state.protocol_name.to_string()),
                socket: Some(sock_str.to_string()),
                total: Some(store.entries().len()),
                pinned: None,
                entry: None,
                items: None,
                ..IpcResponse::default()
            },
            false,
        ),
        "list" => {
            let q = req.query.unwrap_or_default().trim().to_ascii_lowercase();
            let limit = req.limit.unwrap_or(200);
            let mut items: Vec<ClipEntry> = if q.is_empty() {
                store.entries().to_vec()
            } else {
                store
                    .entries()
                    .iter()
                    .filter(|e| e.preview.to_ascii_lowercase().contains(&q))
                    .cloned()
                    .collect()
            };
            let total = store.entries().len();
            if limit > 0 && items.len() > limit {
                items.truncate(limit);
            }
            (
                IpcResponse {
                    ok: true,
                    error: None,
                    protocol: Some(state.protocol_name.to_string()),
                    socket: None,
                    total: Some(total),
                    pinned: None,
                    entry: None,
                    items: Some(items),
                    ..IpcResponse::default()
                },
                false,
            )
        }
        "set" => {
            let text = req.text.unwrap_or_default();
            let mime = if req.mime.trim().is_empty() {
                "text/plain;charset=utf-8".to_string()
            } else {
                req.mime
            };
            let bytes = text.into_bytes();
            match store.store_payload(&mime, &bytes, None) {
                Ok(Some(entry)) => {
                    if let Err(e) = state.set_selection(qh, &entry.mime, bytes) {
                        return (IpcResponse::err(e), true);
                    }
                    (
                        IpcResponse {
                            ok: true,
                            error: None,
                            protocol: None,
                            socket: None,
                            total: Some(store.entries().len()),
                            pinned: None,
                            entry: Some(entry),
                            items: None,
                            ..IpcResponse::default()
                        },
                        true,
                    )
                }
                Ok(None) => (IpcResponse::err("empty or oversized payload"), false),
                Err(e) => (IpcResponse::err(format!("store error: {e}")), false),
            }
        }
        "set_image" | "set-image" => {
            let Some(ref p) = req.path else {
                return (IpcResponse::err("missing path"), false);
            };
            let bytes = match fs::read(p) {
                Ok(b) if !b.is_empty() => b,
                Ok(_) => return (IpcResponse::err("empty image file"), false),
                Err(e) => return (IpcResponse::err(format!("read image error: {e}")), false),
            };
            let mime = if req.mime.trim().is_empty() {
                "image/png".to_string()
            } else {
                req.mime
            };
            match store.store_payload(&mime, &bytes, None) {
                Ok(Some(entry)) => {
                    if let Err(e) = state.set_selection(qh, &entry.mime, bytes) {
                        return (IpcResponse::err(e), true);
                    }
                    (
                        IpcResponse {
                            ok: true,
                            error: None,
                            protocol: None,
                            socket: None,
                            total: Some(store.entries().len()),
                            pinned: None,
                            entry: Some(entry),
                            items: None,
                            ..IpcResponse::default()
                        },
                        true,
                    )
                }
                Ok(None) => (IpcResponse::err("empty or oversized image"), false),
                Err(e) => (IpcResponse::err(format!("store error: {e}")), false),
            }
        }
        "copy" => {
            let Some((entry, bytes)) = store.read_blob(&req.id) else {
                return (IpcResponse::err("entry not found"), false);
            };
            if let Err(e) = state.set_selection(qh, &entry.mime, bytes) {
                return (IpcResponse::err(e), false);
            }
            let bumped = store.bump(&entry.id).unwrap_or(entry);
            (
                IpcResponse {
                    ok: true,
                    error: None,
                    protocol: None,
                    socket: None,
                    total: Some(store.entries().len()),
                    pinned: None,
                    entry: Some(bumped),
                    items: None,
                    ..IpcResponse::default()
                },
                true,
            )
        }
        "delete" => {
            if store.delete(&req.id) {
                (
                    IpcResponse {
                        ok: true,
                        error: None,
                        protocol: None,
                        socket: None,
                        total: Some(store.entries().len()),
                        pinned: None,
                        entry: None,
                        items: None,
                        ..IpcResponse::default()
                    },
                    true,
                )
            } else {
                (IpcResponse::err("entry not found"), false)
            }
        }
        "pin" => match store.toggle_pin(&req.id) {
            Some(pinned) => (
                IpcResponse {
                    ok: true,
                    error: None,
                    protocol: None,
                    socket: None,
                    total: Some(store.entries().len()),
                    pinned: Some(pinned),
                    entry: None,
                    items: None,
                    ..IpcResponse::default()
                },
                true,
            ),
            None => (IpcResponse::err("entry not found"), false),
        },
        "prepare_drag" => match store.materialize_drag_file(&req.id) {
            Ok(p) => (
                IpcResponse {
                    ok: true,
                    path: Some(p.to_string_lossy().into_owned()),
                    ..IpcResponse::default()
                },
                false,
            ),
            Err(e) => (IpcResponse::err(e), false),
        },
        "clear" => {
            let _ = store.clear(req.all.unwrap_or(false));
            (
                IpcResponse {
                    ok: true,
                    error: None,
                    protocol: None,
                    socket: None,
                    total: Some(store.entries().len()),
                    pinned: None,
                    entry: None,
                    items: None,
                    ..IpcResponse::default()
                },
                true,
            )
        }
        other => (IpcResponse::err(format!("unknown cmd: {other}")), false),
    }
}

pub fn run_daemon() -> i32 {
    let emit: Arc<dyn Fn(String) + Send + Sync> = Arc::new(|line: String| {
        let stdout = io::stdout();
        let mut out = stdout.lock();
        let _ = writeln!(out, "{line}");
        let _ = out.flush();
    });
    let shutdown = Arc::new(AtomicBool::new(false));
    run_daemon_core(None, emit, shutdown)
}

pub fn run_embedded(
    rx: Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    let _ = run_daemon_core(Some(rx), emit, shutdown);
}

fn run_daemon_core(
    embedded_rx: Option<Receiver<String>>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) -> i32 {
    let conn = match Connection::connect_to_env() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("clip-d: failed to connect to Wayland display: {e}");
            return 1;
        }
    };

    let (wake_read, wake_write) = match create_nonblock_pipe() {
        Ok(p) => p,
        Err(e) => {
            eprintln!("clip-d: pipe2 failed: {e}");
            return 1;
        }
    };
    let wake_read_fd = wake_read.as_raw_fd();
    let wake_write_fd = wake_write.as_raw_fd();

    let (tx, rx): (Sender<IncomingEvent>, Receiver<IncomingEvent>) = mpsc::channel();

    let mut event_queue: EventQueue<WaylandState> = conn.new_event_queue();
    let qh = event_queue.handle();
    let display = conn.display();
    let _registry = display.get_registry(&qh, ());

    let mut state = WaylandState {
        seat: None,
        ext_mgr: None,
        wlr_mgr: None,
        backend: None,
        protocol_name: "none",
        offer_mimes: HashMap::new(),
        current_offer: None,
        owned_sources: HashMap::new(),
        expect_self_selection: false,
        tx: tx.clone(),
        wake_fd: wake_write_fd,
    };

    if let Err(e) = event_queue.roundtrip(&mut state) {
        eprintln!("clip-d: initial Wayland roundtrip failed: {e}");
        return 1;
    }

    let Some(ref seat) = state.seat else {
        eprintln!("clip-d: no wl_seat advertised by compositor");
        return 1;
    };

    // Prioritize ext_data_control_v1, fall back to zwlr_data_control_v1
    if let Some(mgr) = state.ext_mgr.clone() {
        let dev = mgr.get_data_device(seat, &qh, ());
        state.backend = Some(ActiveBackend::Ext {
            manager: mgr,
            device: dev,
        });
        state.protocol_name = "ext_data_control_v1";
    } else if let Some(mgr) = state.wlr_mgr.clone() {
        let dev = mgr.get_data_device(seat, &qh, ());
        state.backend = Some(ActiveBackend::Wlr {
            manager: mgr,
            device: dev,
        });
        state.protocol_name = "zwlr_data_control_v1";
    } else {
        eprintln!("clip-d: compositor advertises neither ext_data_control_manager_v1 nor zwlr_data_control_manager_v1");
        return 1;
    }

    if let Err(e) = event_queue.roundtrip(&mut state) {
        eprintln!("clip-d: data_control device roundtrip failed: {e}");
        return 1;
    }

    // Bind Unix socket for CLI/external IPC
    let sock_path = socket_path();
    if let Some(parent) = sock_path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let _ = fs::remove_file(&sock_path);
    let listener = match UnixListener::bind(&sock_path) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("clip-d: failed to bind {}: {e}", sock_path.display());
            return 1;
        }
    };
    let _ = fs::set_permissions(&sock_path, fs::Permissions::from_mode(0o600));
    let sock_ident = socket_identity(&sock_path);
    let _ = listener.set_nonblocking(true);
    let sock_fd = listener.as_raw_fd();
    let sock_str = sock_path.to_string_lossy().into_owned();

    // Background command reader thread (embedded mpsc channel OR standalone stdin; 0% CPU idle)
    let stdin_tx = tx.clone();
    let is_embedded = embedded_rx.is_some();
    if let Some(cmd_rx) = embedded_rx {
        thread::spawn(move || {
            for l in cmd_rx {
                let trimmed = l.trim().to_string();
                if !trimmed.is_empty() {
                    let _ = stdin_tx.send(IncomingEvent::StdinCmd(trimmed));
                    let b = [1u8];
                    unsafe {
                        libc::write(wake_write_fd, b.as_ptr() as *const libc::c_void, 1);
                    }
                }
            }
            let _ = stdin_tx.send(IncomingEvent::StdinClosed);
            let b = [1u8];
            unsafe {
                libc::write(wake_write_fd, b.as_ptr() as *const libc::c_void, 1);
            }
        });
    } else {
        thread::spawn(move || {
            let stdin = io::stdin();
            for line in stdin.lock().lines() {
                match line {
                    Ok(l) => {
                        let trimmed = l.trim().to_string();
                        if !trimmed.is_empty() {
                            let _ = stdin_tx.send(IncomingEvent::StdinCmd(trimmed));
                            let b = [1u8];
                            unsafe {
                                libc::write(wake_write_fd, b.as_ptr() as *const libc::c_void, 1);
                            }
                        }
                    }
                    Err(_) => break,
                }
            }
            let _ = stdin_tx.send(IncomingEvent::StdinClosed);
            let b = [1u8];
            unsafe {
                libc::write(wake_write_fd, b.as_ptr() as *const libc::c_void, 1);
            }
        });
    }

    let mut store = ClipStore::open_default();
    emit_push(&*emit, "ready", state.protocol_name, &sock_str, &store);

    // Event-driven poll(2) loop — blocks completely when idle (0.0% CPU)
    let mut running = true;
    while running && !shutdown.load(Ordering::Relaxed) {
        let _ = event_queue.dispatch_pending(&mut state);
        let _ = conn.flush();

        let read_guard = event_queue.prepare_read();
        let wl_fd = match &read_guard {
            Some(g) => g.connection_fd().as_raw_fd(),
            None => {
                // Pending events exist; dispatch immediately without blocking
                continue;
            }
        };

        let mut pfds = [
            libc::pollfd {
                fd: wl_fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: sock_fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: wake_read_fd,
                events: libc::POLLIN,
                revents: 0,
            },
        ];

        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), pfds.len() as libc::nfds_t, -1) };
        if rc < 0 {
            drop(read_guard);
            if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }

        // 1. Wayland display readable
        if (pfds[0].revents & (libc::POLLERR | libc::POLLHUP)) != 0 {
            drop(read_guard);
            break;
        }
        if (pfds[0].revents & libc::POLLIN) != 0 {
            if let Some(g) = read_guard {
                if g.read().is_err() {
                    break;
                }
            }
            if event_queue.dispatch_pending(&mut state).is_err() {
                break;
            }
        } else {
            drop(read_guard);
        }

        // 2. Unix socket client connections
        if (pfds[1].revents & libc::POLLIN) != 0 {
            while let Ok((mut stream, _)) = listener.accept() {
                let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
                let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
                let mut reader = BufReader::new(&stream);
                let mut line = String::new();
                if reader.read_line(&mut line).is_ok() && !line.trim().is_empty() {
                    let (resp, changed) = match serde_json::from_str::<IpcRequest>(line.trim()) {
                        Ok(req) => {
                            handle_ipc_request(req, &mut store, &mut state, &qh, &sock_str)
                        }
                        Err(e) => (IpcResponse::err(format!("invalid json: {e}")), false),
                    };
                    if let Ok(resp_str) = serde_json::to_string(&resp) {
                        let _ = writeln!(stream, "{resp_str}");
                        let _ = stream.flush();
                    }
                    if changed {
                        let _ = conn.flush();
                        emit_push(&*emit, "changed", state.protocol_name, &sock_str, &store);
                    }
                }
            }
        }

        // 3. Wake pipe (async offer reads & stdin NDJSON commands)
        if (pfds[2].revents & libc::POLLIN) != 0 {
            let mut drain = [0u8; 64];
            while unsafe {
                libc::read(
                    wake_read_fd,
                    drain.as_mut_ptr() as *mut libc::c_void,
                    drain.len(),
                )
            } > 0
            {}

            while let Ok(ev) = rx.try_recv() {
                match ev {
                    IncomingEvent::OfferRead { mime, bytes } => {
                        if let Ok(Some(_)) = store.store_payload(&mime, &bytes, None) {
                            emit_push(&*emit, "changed", state.protocol_name, &sock_str, &store);
                        }
                    }
                    IncomingEvent::StdinCmd(line) => {
                        if let Ok(req) = serde_json::from_str::<IpcRequest>(&line) {
                            if req.cmd == "quit" || req.cmd == "exit" {
                                running = false;
                                break;
                            }
                            let req_id = req.req_id.clone();
                            if req_id.is_empty() && (req.cmd == "snapshot" || req.cmd == "list") {
                                emit_push(
                                    &*emit,
                                    "ready",
                                    state.protocol_name,
                                    &sock_str,
                                    &store,
                                );
                                continue;
                            }
                            let (resp, changed) =
                                handle_ipc_request(req, &mut store, &mut state, &qh, &sock_str);
                            if !req_id.is_empty() {
                                if let Ok(mut val) = serde_json::to_value(&resp) {
                                    if let Some(obj) = val.as_object_mut() {
                                        obj.insert(
                                            "type".to_string(),
                                            serde_json::Value::String("reply".to_string()),
                                        );
                                        obj.insert(
                                            "id".to_string(),
                                            serde_json::Value::String(req_id),
                                        );
                                    }
                                    emit(val.to_string());
                                }
                            }
                            if changed {
                                let _ = conn.flush();
                                emit_push(
                                    &*emit,
                                    "changed",
                                    state.protocol_name,
                                    &sock_str,
                                    &store,
                                );
                            }
                        }
                    }
                    IncomingEvent::StdinClosed => {
                        if is_embedded || shutdown.load(Ordering::Relaxed) {
                            running = false;
                            break;
                        }
                    }
                }
            }
        }
    }

    // Keep wake_write alive until daemon exits
    let _ = (&wake_read, &wake_write);
    // Only unlink the socket if it still belongs to this daemon instance.
    if sock_ident.is_some() && socket_identity(&sock_path) == sock_ident {
        let _ = fs::remove_file(&sock_path);
    }
    0
}

fn send_ipc_at(path: &Path, req: &serde_json::Value) -> Result<String, String> {
    let mut stream = UnixStream::connect(path)
        .map_err(|e| format!("failed to connect to {}: {e}", path.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
    writeln!(stream, "{req}").map_err(|e| format!("write error: {e}"))?;
    stream.flush().map_err(|e| format!("flush error: {e}"))?;
    let mut resp = String::new();
    let mut reader = BufReader::new(stream);
    reader
        .read_line(&mut resp)
        .map_err(|e| format!("read error: {e}"))?;
    Ok(resp.trim().to_string())
}

/// Send a clip-service request through `$XDG_RUNTIME_DIR/qsua/daemon.sock`,
/// waiting for the correlated `{"type":"reply","id":...}` emitted by the
/// embedded clip service. Non-reply broadcast events (hello, clip ready,
/// snapshots) are skipped.
fn send_clip_via_daemon(req: &serde_json::Value) -> Result<serde_json::Value, String> {
    let path = daemon_socket_path();
    let mut payload = req
        .as_object()
        .cloned()
        .ok_or_else(|| "clip request must be a JSON object".to_string())?;
    let req_id = unique_req_id();
    payload.insert(
        "reqId".to_string(),
        serde_json::Value::String(req_id.clone()),
    );
    let line = serde_json::json!({
        "svc": "clip",
        "payload": serde_json::Value::Object(payload),
    });
    let mut stream = UnixStream::connect(&path)
        .map_err(|e| format!("failed to connect to {}: {e}", path.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(4)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(4)));
    writeln!(stream, "{line}").map_err(|e| format!("write error: {e}"))?;
    stream.flush().map_err(|e| format!("flush error: {e}"))?;
    let mut reader = BufReader::new(stream);
    let mut raw = String::new();
    for _ in 0..64 {
        raw.clear();
        let n = reader
            .read_line(&mut raw)
            .map_err(|e| format!("read error: {e}"))?;
        if n == 0 {
            return Err("daemon closed connection before clip reply".to_string());
        }
        let Ok(val) = serde_json::from_str::<serde_json::Value>(raw.trim()) else {
            continue;
        };
        let is_reply = val.get("type").and_then(|v| v.as_str()) == Some("reply");
        let matches_id = val.get("id").and_then(|v| v.as_str()) == Some(req_id.as_str());
        if is_reply && matches_id {
            if val.get("ok").and_then(|v| v.as_bool()) == Some(true) {
                return Ok(val);
            }
            let err = val
                .get("error")
                .and_then(|v| v.as_str())
                .unwrap_or("clip service returned error")
                .to_string();
            return Err(err);
        }
    }
    Err("timed out waiting for clip reply".to_string())
}

/// Primary path: ask the embedded clip service inside `qsua daemon` to set the image.
pub fn set_image_via_daemon(path: &str, mime: &str) -> Result<serde_json::Value, String> {
    send_clip_via_daemon(&serde_json::json!({
        "cmd": "set_image",
        "path": path,
        "mime": mime,
    }))
}

/// Secondary path: legacy standalone `qsua-clip.sock` daemon.
pub fn set_image_via_legacy_socket(path: &str, mime: &str) -> Result<serde_json::Value, String> {
    let path_sock = socket_path();
    let resp = send_ipc_at(
        &path_sock,
        &serde_json::json!({
            "cmd": "set_image",
            "path": path,
            "mime": mime,
        }),
    )?;
    let val: serde_json::Value =
        serde_json::from_str(&resp).map_err(|e| format!("invalid clip-d response: {e}"))?;
    if val.get("ok").and_then(|v| v.as_bool()) == Some(true) {
        Ok(val)
    } else {
        Err(val
            .get("error")
            .and_then(|v| v.as_str())
            .unwrap_or("clip-d set_image failed")
            .to_string())
    }
}

pub fn send_ipc(req: &serde_json::Value) -> Result<String, String> {
    let legacy_path = socket_path();
    let legacy_err = match send_ipc_at(&legacy_path, req) {
        Ok(resp) => return Ok(resp),
        Err(e) => e,
    };
    match send_clip_via_daemon(req) {
        Ok(val) => Ok(val.to_string()),
        Err(daemon_err) => Err(format!("{legacy_err}; daemon: {daemon_err}")),
    }
}
