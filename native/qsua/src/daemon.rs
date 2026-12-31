//! Unified multiplexed background daemon (`qsua daemon`).
//!
//! Runs all 5 background services (`hypr`, `ctrl`, `media`, `sysmon`, `clip`) plus
//! on-demand RPC handlers (`rpc.rs`) inside a single OS process, supporting both:
//! - Multi-client Unix socket (`--socket <path>`, default `$XDG_RUNTIME_DIR/qsua/daemon.sock`,
//!   dir `0700`, socket `0600`, `--idle-exit <sec>`) with `apiVersion: 2`, `hello`/`capabilities`,
//!   per-client lease/refcount subscriptions (`sysmon`, `media`), and non-blocking backpressure.
//! - Legacy `--stdio` NDJSON mode for tests & CLI debugging.

use crate::rpc::{self, RpcState};
use serde::Serialize;
use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::panic::{self, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const SERVICE_NAMES: [&str; 5] = ["hypr", "ctrl", "media", "sysmon", "clip"];
const API_VERSION: u32 = 2;
const CAPABILITIES: [&str; 25] = [
    "socket",
    "lease",
    "backpressure",
    "comp",
    "http",
    "sse",
    "notes",
    "search",
    "search.files",
    "wall",
    "wall.analyze",
    "shot.prelock",
    "sysmon.battery",
    "sysmon.smart",
    "fs.writeSecret",
    "fs.removeTemp",
    "pkg",
    "cursor",
    "ctrl.powerProfile",
    "ctrl.systemd",
    "ctrl.nightlight",
    "ctrl.dpms",
    "ctrl.ddc",
    "ctrl.btAgent",
    "media.sound",
];

pub fn default_socket_path() -> PathBuf {
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| {
            let uid = unsafe { libc::getuid() };
            format!("/run/user/{uid}")
        });
    PathBuf::from(rt).join("qsua").join("daemon.sock")
}

/// Thread-safe NDJSON multiplexer writing single atomic lines with `"svc":"<name>"`.
/// Supports either a single `Write` sink (stdio/tests) or a multi-client `ClientHub` (Unix socket).
#[derive(Clone)]
pub struct MuxEmitter {
    target: EmitTarget,
}

#[derive(Clone)]
enum EmitTarget {
    Writer(Arc<Mutex<Box<dyn Write + Send>>>),
    Hub(ClientHub),
}

impl MuxEmitter {
    pub fn stdout() -> Self {
        Self::from_writer(Box::new(BufWriter::new(io::stdout())))
    }

    pub fn from_writer(writer: Box<dyn Write + Send>) -> Self {
        Self {
            target: EmitTarget::Writer(Arc::new(Mutex::new(writer))),
        }
    }

    pub fn from_hub(hub: ClientHub) -> Self {
        Self {
            target: EmitTarget::Hub(hub),
        }
    }

    /// Inject `"svc":"<svc>"` into a JSON object line and flush/broadcast atomically.
    pub fn emit_json(&self, svc: &str, raw_json: &str) {
        let trimmed = raw_json.trim();
        if trimmed.is_empty() {
            return;
        }
        let line = inject_svc_field(svc, trimmed);
        match &self.target {
            EmitTarget::Writer(out) => {
                if let Ok(mut w) = out.lock() {
                    let _ = w.write_all(line.as_bytes());
                    let _ = w.write_all(b"\n");
                    let _ = w.flush();
                }
            }
            EmitTarget::Hub(hub) => {
                // High-frequency sysmon/spectrum frames are drop-coalesced on full client queues
                let droppable = svc == "sysmon"
                    || (svc == "media" && trimmed.contains("\"type\":\"spectrum\""));
                hub.broadcast(line, droppable);
            }
        }
    }

    pub fn emit_value(&self, svc: &str, val: &JsonValue) {
        if let Ok(s) = serde_json::to_string(val) {
            self.emit_json(svc, &s);
        }
    }

    pub fn sink_for(&self, svc: &'static str) -> Arc<dyn Fn(String) + Send + Sync> {
        let me = self.clone();
        Arc::new(move |line: String| {
            me.emit_json(svc, &line);
        })
    }
}

fn inject_svc_field(svc: &str, trimmed: &str) -> String {
    if trimmed == "{}" {
        return format!("{{\"svc\":\"{svc}\"}}");
    }
    if let Some(rest) = trimmed.strip_prefix('{') {
        format!("{{\"svc\":\"{svc}\",{rest}")
    } else {
        serde_json::to_string(&json!({ "svc": svc, "raw": trimmed }))
            .unwrap_or_else(|_| format!("{{\"svc\":\"{svc}\"}}"))
    }
}

/// Non-blocking multi-client broadcaster with bounded per-client queues.
#[derive(Clone, Default)]
pub struct ClientHub {
    clients: Arc<Mutex<HashMap<u64, mpsc::SyncSender<String>>>>,
    next_id: Arc<AtomicU64>,
}

impl ClientHub {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register(&self, stream: UnixStream) -> (u64, mpsc::SyncSender<String>) {
        let id = self.next_id.fetch_add(1, Ordering::SeqCst) + 1;
        let (tx, rx) = mpsc::sync_channel::<String>(256);
        if let Ok(mut map) = self.clients.lock() {
            map.insert(id, tx.clone());
        }
        let hub = self.clone();
        thread::Builder::new()
            .name(format!("qsua-cli-w-{id}"))
            .spawn(move || {
                let mut writer = BufWriter::new(stream);
                for line in rx {
                    if writer.write_all(line.as_bytes()).is_err()
                        || writer.write_all(b"\n").is_err()
                        || writer.flush().is_err()
                    {
                        break;
                    }
                }
                hub.unregister(id);
            })
            .ok();
        (id, tx)
    }

    pub fn unregister(&self, id: u64) {
        if let Ok(mut map) = self.clients.lock() {
            map.remove(&id);
        }
    }

    pub fn count(&self) -> usize {
        self.clients.lock().map(|m| m.len()).unwrap_or(0)
    }

    pub fn send_to(&self, id: u64, line: String) {
        if let Ok(map) = self.clients.lock() {
            if let Some(tx) = map.get(&id) {
                let _ = tx.try_send(line);
            }
        }
    }

    pub fn broadcast(&self, line: String, _droppable: bool) {
        let senders: Vec<mpsc::SyncSender<String>> = match self.clients.lock() {
            Ok(map) => map.values().cloned().collect(),
            Err(_) => return,
        };
        for tx in senders {
            // Non-blocking try_send ensures a slow client never stalls the daemon
            let _ = tx.try_send(line.clone());
        }
    }
}

/// Refcounted per-client subscription leases for `sysmon` and `media` (viz).
/// Automatically releases all leases when a client disconnects.
#[derive(Clone, Default)]
pub struct LeaseManager {
    inner: Arc<Mutex<HashMap<(u64, String), u64>>>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LeaseChange {
    pub target: String,
    pub active_count: usize,
    pub min_interval_ms: Option<u64>,
}

impl LeaseManager {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn subscribe(&self, client_id: u64, target: &str, interval_ms: u64) -> LeaseChange {
        let mut g = self.inner.lock().unwrap();
        g.insert((client_id, target.to_string()), interval_ms.max(100));
        Self::summarize(&g, target)
    }

    pub fn unsubscribe(&self, client_id: u64, target: &str) -> LeaseChange {
        let mut g = self.inner.lock().unwrap();
        g.remove(&(client_id, target.to_string()));
        Self::summarize(&g, target)
    }

    pub fn release_client(&self, client_id: u64) -> Vec<LeaseChange> {
        let mut g = self.inner.lock().unwrap();
        let targets: Vec<String> = g
            .keys()
            .filter(|(cid, _)| *cid == client_id)
            .map(|(_, t)| t.clone())
            .collect();
        for t in &targets {
            g.remove(&(client_id, t.clone()));
        }
        targets
            .into_iter()
            .map(|t| Self::summarize(&g, &t))
            .collect()
    }

    fn summarize(map: &HashMap<(u64, String), u64>, target: &str) -> LeaseChange {
        let mut count = 0usize;
        let mut min_iv: Option<u64> = None;
        for ((_, t), &iv) in map {
            if t == target {
                count += 1;
                min_iv = Some(min_iv.map(|m| m.min(iv)).unwrap_or(iv));
            }
        }
        LeaseChange {
            target: target.to_string(),
            active_count: count,
            min_interval_ms: min_iv,
        }
    }
}

fn apply_lease_change(ch: &LeaseChange, slots: &HashMap<&'static str, SvcSenderSlot>) {
    match ch.target.as_str() {
        "sysmon" => {
            if let Some(slot) = slots.get("sysmon") {
                if let Ok(g) = slot.lock() {
                    if let Some(ref tx) = *g {
                        if ch.active_count > 0 {
                            let _ = tx.send("mode full".to_string());
                        } else {
                            let _ = tx.send("mode paused".to_string());
                        }
                    }
                }
            }
        }
        "media" | "media.viz" => {
            if let Some(slot) = slots.get("media") {
                if let Ok(g) = slot.lock() {
                    if let Some(ref tx) = *g {
                        if ch.active_count == 0 {
                            let _ = tx.send(r#"{"cmd":"viz.unsubscribe"}"#.to_string());
                        }
                    }
                }
            }
        }
        _ => {}
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ServiceStatus {
    pub status: String,
    pub restarts: u32,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub last_error: String,
}

type SvcSenderSlot = Arc<Mutex<Option<mpsc::Sender<String>>>>;
type StatusMap = Arc<Mutex<HashMap<String, ServiceStatus>>>;

fn backoff_for_attempt(attempt: u32) -> Duration {
    match attempt {
        0 => Duration::from_millis(200),
        1 => Duration::from_millis(1000),
        _ => Duration::from_millis(3000),
    }
}

fn panic_payload_to_string(p: Box<dyn std::any::Any + Send>) -> String {
    if let Some(s) = p.downcast_ref::<&str>() {
        (*s).to_string()
    } else if let Some(s) = p.downcast_ref::<String>() {
        s.clone()
    } else {
        "panic".to_string()
    }
}

/// Spawn a panic-isolated supervisor thread for a single embedded service.
fn spawn_supervised<F>(
    name: &'static str,
    tx_slot: SvcSenderSlot,
    statuses: StatusMap,
    emitter: MuxEmitter,
    shutdown: Arc<AtomicBool>,
    backoff_override: Option<Duration>,
    runner: F,
) -> thread::JoinHandle<()>
where
    F: Fn(mpsc::Receiver<String>, Arc<dyn Fn(String) + Send + Sync>, Arc<AtomicBool>)
        + Send
        + Sync
        + 'static,
{
    let sink = emitter.sink_for(name);
    thread::Builder::new()
        .name(format!("qsua-sup-{name}"))
        .spawn(move || {
            let mut attempt: u32 = 0;
            loop {
                if shutdown.load(Ordering::Relaxed) {
                    break;
                }

                let (tx, rx) = mpsc::channel::<String>();
                if let Ok(mut slot) = tx_slot.lock() {
                    *slot = Some(tx);
                }
                if let Ok(mut map) = statuses.lock() {
                    let entry = map.entry(name.to_string()).or_insert(ServiceStatus {
                        status: "running".to_string(),
                        restarts: 0,
                        last_error: String::new(),
                    });
                    entry.status = "running".to_string();
                }

                let res = panic::catch_unwind(AssertUnwindSafe(|| {
                    runner(rx, Arc::clone(&sink), Arc::clone(&shutdown));
                }));

                if let Ok(mut slot) = tx_slot.lock() {
                    *slot = None;
                }

                if shutdown.load(Ordering::Relaxed) {
                    if let Ok(mut map) = statuses.lock() {
                        if let Some(st) = map.get_mut(name) {
                            st.status = "stopped".to_string();
                        }
                    }
                    break;
                }

                let reason = match res {
                    Ok(()) => "exited unexpectedly".to_string(),
                    Err(p) => format!("panic: {}", panic_payload_to_string(p)),
                };

                let restarts = if let Ok(mut map) = statuses.lock() {
                    let st = map.entry(name.to_string()).or_insert(ServiceStatus {
                        status: "restarting".to_string(),
                        restarts: 0,
                        last_error: String::new(),
                    });
                    st.restarts += 1;
                    st.status = "restarting".to_string();
                    st.last_error = reason.clone();
                    st.restarts
                } else {
                    attempt + 1
                };

                emitter.emit_value(
                    "daemon",
                    &json!({
                        "type": "service_restarted",
                        "target": name,
                        "restarts": restarts,
                        "reason": reason,
                    }),
                );

                let delay = backoff_override.unwrap_or_else(|| backoff_for_attempt(attempt));
                attempt = attempt.saturating_add(1);

                let slice = Duration::from_millis(25);
                let mut waited = Duration::ZERO;
                while waited < delay && !shutdown.load(Ordering::Relaxed) {
                    let step = (delay - waited).min(slice);
                    thread::sleep(step);
                    waited += step;
                }
            }
        })
        .expect("failed to spawn supervisor thread")
}

/// Parse one incoming NDJSON command line and route it to the target service or RPC worker.
/// Returns `true` if the daemon should keep running, `false` on `daemon quit`.
#[allow(dead_code)]
pub fn route_incoming_line(
    line: &str,
    slots: &HashMap<&'static str, SvcSenderSlot>,
    statuses: &StatusMap,
    emitter: &MuxEmitter,
) -> bool {
    let leases = LeaseManager::new();
    let rpc_state = RpcState::default();
    let em = emitter.clone();
    let reply: rpc::ReplyFn = Arc::new(move |val: JsonValue| {
        let svc = val
            .get("svc")
            .and_then(|s| s.as_str())
            .unwrap_or("daemon")
            .to_string();
        em.emit_value(&svc, &val);
    });
    route_incoming_for_client(0, line, slots, statuses, emitter, &leases, &rpc_state, reply)
}

#[allow(clippy::too_many_arguments)]
fn route_incoming_for_client(
    client_id: u64,
    line: &str,
    slots: &HashMap<&'static str, SvcSenderSlot>,
    statuses: &StatusMap,
    emitter: &MuxEmitter,
    leases: &LeaseManager,
    rpc_state: &RpcState,
    reply: rpc::ReplyFn,
) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() {
        return true;
    }
    let Ok(val) = serde_json::from_str::<JsonValue>(trimmed) else {
        return true;
    };
    let Some(svc) = val.get("svc").and_then(|v| v.as_str()) else {
        return true;
    };

    if svc == "daemon" {
        let id = val.get("id").cloned().unwrap_or(JsonValue::Null);
        let cmd = val
            .get("cmd")
            .and_then(|v| v.as_str())
            .or_else(|| {
                val.get("payload")
                    .and_then(|p| p.get("cmd"))
                    .and_then(|v| v.as_str())
            })
            .unwrap_or("");
        match cmd {
            "status" => {
                let snap = statuses.lock().map(|m| m.clone()).unwrap_or_default();
                reply(json!({
                    "svc": "daemon",
                    "type": "status",
                    "id": id,
                    "apiVersion": API_VERSION,
                    "pid": std::process::id(),
                    "services": snap,
                    "capabilities": CAPABILITIES,
                }));
            }
            "subscribe" => {
                let target = val
                    .get("target")
                    .and_then(|v| v.as_str())
                    .or_else(|| val.get("args").and_then(|a| a.get("target")).and_then(|v| v.as_str()))
                    .unwrap_or("");
                let interval_ms = val
                    .get("intervalMs")
                    .and_then(|v| v.as_u64())
                    .or_else(|| val.get("args").and_then(|a| a.get("intervalMs")).and_then(|v| v.as_u64()))
                    .unwrap_or(1000);
                if !target.is_empty() {
                    let ch = leases.subscribe(client_id, target, interval_ms);
                    apply_lease_change(&ch, slots);
                    reply(json!({
                        "svc": "daemon",
                        "type": "reply",
                        "id": id,
                        "ok": true,
                        "data": {
                            "target": ch.target,
                            "activeCount": ch.active_count,
                            "minIntervalMs": ch.min_interval_ms,
                        }
                    }));
                }
            }
            "unsubscribe" => {
                let target = val
                    .get("target")
                    .and_then(|v| v.as_str())
                    .or_else(|| val.get("args").and_then(|a| a.get("target")).and_then(|v| v.as_str()))
                    .unwrap_or("");
                if !target.is_empty() {
                    let ch = leases.unsubscribe(client_id, target);
                    apply_lease_change(&ch, slots);
                    reply(json!({
                        "svc": "daemon",
                        "type": "reply",
                        "id": id,
                        "ok": true,
                        "data": {
                            "target": ch.target,
                            "activeCount": ch.active_count,
                        }
                    }));
                }
            }
            "quit" | "exit" => return false,
            _ => {}
        }
        return true;
    }

    // On-demand RPC handlers (`fs`, `http`, `notes`, `search`, `wall`, `pkg`, `cursor`, `sysmon.battery/smart/...`, `ctrl.powerProfile/systemd`)
    if rpc::try_handle(svc, &val, rpc_state, Arc::clone(&reply)) {
        return true;
    }

    let Some(slot) = slots.get(svc) else {
        emitter.emit_value(
            "daemon",
            &json!({
                "type": "reply",
                "id": val.get("id").cloned().unwrap_or(JsonValue::Null),
                "ok": false,
                "error": format!("unknown service: {svc}"),
            }),
        );
        return true;
    };

    let msg_line = if let Some(payload) = val.get("payload") {
        match payload {
            JsonValue::String(s) => s.clone(),
            other => serde_json::to_string(other).unwrap_or_default(),
        }
    } else {
        trimmed.to_string()
    };

    if msg_line.is_empty() {
        return true;
    }

    if let Ok(guard) = slot.lock() {
        if let Some(ref tx) = *guard {
            let _ = tx.send(msg_line);
        }
    }
    true
}

fn spawn_all_services(
    slots: &HashMap<&'static str, SvcSenderSlot>,
    statuses: &StatusMap,
    emitter: &MuxEmitter,
    shutdown: &Arc<AtomicBool>,
) -> Vec<thread::JoinHandle<()>> {
    let mut handles = Vec::with_capacity(SERVICE_NAMES.len());
    handles.push(spawn_supervised(
        "hypr",
        Arc::clone(&slots["hypr"]),
        Arc::clone(statuses),
        emitter.clone(),
        Arc::clone(shutdown),
        None,
        crate::comp::run_embedded_service,
    ));
    handles.push(spawn_supervised(
        "ctrl",
        Arc::clone(&slots["ctrl"]),
        Arc::clone(statuses),
        emitter.clone(),
        Arc::clone(shutdown),
        None,
        ctrl_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "media",
        Arc::clone(&slots["media"]),
        Arc::clone(statuses),
        emitter.clone(),
        Arc::clone(shutdown),
        None,
        media_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "sysmon",
        Arc::clone(&slots["sysmon"]),
        Arc::clone(statuses),
        emitter.clone(),
        Arc::clone(shutdown),
        None,
        sysmon_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "clip",
        Arc::clone(&slots["clip"]),
        Arc::clone(statuses),
        emitter.clone(),
        Arc::clone(shutdown),
        None,
        clip_d::run_embedded,
    ));
    handles
}

fn socket_identity(path: &Path) -> Option<(u64, u64)> {
    fs::metadata(path).ok().map(|m| (m.dev(), m.ino()))
}

fn bind_daemon_socket(sock_path: &Path) -> Result<UnixListener, i32> {
    if let Some(parent) = sock_path.parent() {
        let _ = fs::create_dir_all(parent);
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }
    if sock_path.exists() {
        // Single-instance check: if another live daemon answers, exit 0 cleanly
        if UnixStream::connect(sock_path).is_ok() {
            return Err(0);
        }
        let _ = fs::remove_file(sock_path);
    }
    let listener = match UnixListener::bind(sock_path) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("qsua daemon: bind {} failed: {e}", sock_path.display());
            return Err(1);
        }
    };
    let _ = fs::set_permissions(sock_path, fs::Permissions::from_mode(0o600));
    let _ = listener.set_nonblocking(true);
    Ok(listener)
}

fn run_socket_mode(sock_path: PathBuf, idle_exit_secs: Option<u64>) -> i32 {
    let mut listener = match bind_daemon_socket(&sock_path) {
        Ok(l) => l,
        Err(code) => return code,
    };
    let mut sock_ident = socket_identity(&sock_path);
    let mut last_sock_guard = Instant::now();

    let hub = ClientHub::new();
    let emitter = MuxEmitter::from_hub(hub.clone());
    let shutdown = Arc::new(AtomicBool::new(false));
    let statuses: StatusMap = Arc::new(Mutex::new(HashMap::new()));
    let leases = LeaseManager::new();
    let rpc_state = RpcState::default();

    let mut slots_raw: HashMap<&'static str, SvcSenderSlot> = HashMap::new();
    for name in SERVICE_NAMES {
        slots_raw.insert(name, Arc::new(Mutex::new(None)));
    }
    let slots = Arc::new(slots_raw);
    let _handles = spawn_all_services(&slots, &statuses, &emitter, &shutdown);

    let mut last_active = Instant::now();
    let mut ever_connected = false;

    while !shutdown.load(Ordering::Relaxed) {
        // Self-heal if our socket path vanished (e.g. runtime cleanup removed
        // the directory while the daemon stayed alive). Existing accepted
        // connections remain valid; we just rebind the public path.
        if last_sock_guard.elapsed() >= Duration::from_secs(1) {
            last_sock_guard = Instant::now();
            if fs::metadata(&sock_path).is_err() {
                if let Some(parent) = sock_path.parent() {
                    let _ = fs::create_dir_all(parent);
                    let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
                }
                if let Ok(new_listener) = UnixListener::bind(&sock_path) {
                    let _ = fs::set_permissions(&sock_path, fs::Permissions::from_mode(0o600));
                    let _ = new_listener.set_nonblocking(true);
                    listener = new_listener;
                    sock_ident = socket_identity(&sock_path);
                }
            }
        }
        match listener.accept() {
            Ok((stream, _)) => {
                ever_connected = true;
                last_active = Instant::now();
                let _ = stream.set_nonblocking(false);
                let read_stream = match stream.try_clone() {
                    Ok(s) => s,
                    Err(_) => continue,
                };
                let (client_id, _) = hub.register(stream);

                // Send immediate hello + capabilities to the newly connected client
                let hello = json!({
                    "svc": "daemon",
                    "type": "hello",
                    "apiVersion": API_VERSION,
                    "pid": std::process::id(),
                    "services": SERVICE_NAMES,
                    "capabilities": CAPABILITIES,
                });
                if let Ok(s) = serde_json::to_string(&hello) {
                    hub.send_to(client_id, s);
                }

                // Trigger fresh snapshots for ALL embedded services so newly attached/reloaded
                // clients immediately receive hypr, ctrl (Wi-Fi/brightness/power), media, and clip state.
                if let Ok(g) = slots["hypr"].lock() {
                    if let Some(ref tx) = *g {
                        let _ = tx.send(r#"{"id":0,"cmd":"snapshot","args":{}}"#.to_string());
                    }
                }
                if let Ok(g) = slots["ctrl"].lock() {
                    if let Some(ref tx) = *g {
                        let _ = tx.send(r#"{"id":0,"cmd":"snapshot","args":{}}"#.to_string());
                    }
                }
                if let Ok(g) = slots["media"].lock() {
                    if let Some(ref tx) = *g {
                        let _ = tx.send(r#"{"id":0,"cmd":"snapshot","args":{}}"#.to_string());
                    }
                }
                if let Ok(g) = slots["clip"].lock() {
                    if let Some(ref tx) = *g {
                        let _ = tx.send(r#"{"cmd":"snapshot"}"#.to_string());
                    }
                }

                let c_hub = hub.clone();
                let c_slots = Arc::clone(&slots);
                let c_statuses = Arc::clone(&statuses);
                let c_emitter = emitter.clone();
                let c_leases = leases.clone();
                let c_rpc = rpc_state.clone();
                let c_shutdown = Arc::clone(&shutdown);

                thread::Builder::new()
                    .name(format!("qsua-cli-r-{client_id}"))
                    .spawn(move || {
                        let hub_for_reply = c_hub.clone();
                        let reply: rpc::ReplyFn = Arc::new(move |val: JsonValue| {
                            if let Ok(s) = serde_json::to_string(&val) {
                                hub_for_reply.send_to(client_id, s);
                            }
                        });
                        let reader = BufReader::new(read_stream);
                        for line_res in reader.lines() {
                            let Ok(line) = line_res else { break };
                            let keep = route_incoming_for_client(
                                client_id,
                                &line,
                                &c_slots,
                                &c_statuses,
                                &c_emitter,
                                &c_leases,
                                &c_rpc,
                                Arc::clone(&reply),
                            );
                            if !keep {
                                c_shutdown.store(true, Ordering::SeqCst);
                                break;
                            }
                        }
                        c_hub.unregister(client_id);
                        let released = c_leases.release_client(client_id);
                        for ch in released {
                            apply_lease_change(&ch, &c_slots);
                        }
                    })
                    .ok();
            }
            Err(ref e) if e.kind() == io::ErrorKind::WouldBlock => {
                if hub.count() > 0 {
                    last_active = Instant::now();
                } else if let Some(idle_s) = idle_exit_secs {
                    let grace = if ever_connected { idle_s } else { idle_s.max(30) };
                    if last_active.elapsed() >= Duration::from_secs(grace) {
                        break;
                    }
                }
                thread::sleep(Duration::from_millis(50));
            }
            Err(_) => {
                thread::sleep(Duration::from_millis(100));
            }
        }
    }

    shutdown.store(true, Ordering::SeqCst);
    for slot in slots.values() {
        if let Ok(mut g) = slot.lock() {
            *g = None;
        }
    }
    if sock_ident.is_some() && socket_identity(&sock_path) == sock_ident {
        let _ = fs::remove_file(&sock_path);
    }
    thread::sleep(Duration::from_millis(80));
    std::process::exit(0);
}

pub fn run(args: &[String]) -> i32 {
    // Clean up any orphaned pre-lock frames from a previous crash on daemon startup
    let _ = shot_ctl::capture::cleanup_prelock(None);

    let mut use_stdio = false;
    let mut socket_path: Option<PathBuf> = None;
    let mut idle_exit_secs: Option<u64> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--stdio" => use_stdio = true,
            "--socket" => {
                i += 1;
                if i < args.len() {
                    socket_path = Some(PathBuf::from(&args[i]));
                } else {
                    socket_path = Some(default_socket_path());
                }
            }
            "--idle-exit" => {
                i += 1;
                if i < args.len() {
                    idle_exit_secs = args[i].parse::<u64>().ok();
                }
            }
            _ => {}
        }
        i += 1;
    }

    if !use_stdio && socket_path.is_some() {
        return run_socket_mode(socket_path.unwrap_or_else(default_socket_path), idle_exit_secs);
    }

    // Legacy stdio NDJSON mode
    let emitter = MuxEmitter::stdout();
    let shutdown = Arc::new(AtomicBool::new(false));
    let statuses: StatusMap = Arc::new(Mutex::new(HashMap::new()));
    let leases = LeaseManager::new();
    let rpc_state = RpcState::default();
    let mut slots: HashMap<&'static str, SvcSenderSlot> = HashMap::new();
    for name in SERVICE_NAMES {
        slots.insert(name, Arc::new(Mutex::new(None)));
    }
    let _handles = spawn_all_services(&slots, &statuses, &emitter, &shutdown);

    emitter.emit_value(
        "daemon",
        &json!({
            "type": "ready",
            "apiVersion": API_VERSION,
            "pid": std::process::id(),
            "services": SERVICE_NAMES,
            "capabilities": CAPABILITIES,
        }),
    );

    let em_for_reply = emitter.clone();
    let reply: rpc::ReplyFn = Arc::new(move |val: JsonValue| {
        let svc = val
            .get("svc")
            .and_then(|s| s.as_str())
            .unwrap_or("daemon")
            .to_string();
        em_for_reply.emit_value(&svc, &val);
    });

    let stdin = io::stdin();
    for line_res in stdin.lock().lines() {
        let Ok(line) = line_res else { break };
        if !route_incoming_for_client(
            1,
            &line,
            &slots,
            &statuses,
            &emitter,
            &leases,
            &rpc_state,
            Arc::clone(&reply),
        ) {
            break;
        }
    }

    shutdown.store(true, Ordering::SeqCst);
    for slot in slots.values() {
        if let Ok(mut g) = slot.lock() {
            *g = None;
        }
    }
    thread::sleep(Duration::from_millis(80));
    std::process::exit(0);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicUsize;

    struct SharedBuf(Arc<Mutex<Vec<u8>>>);
    impl Write for SharedBuf {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            let mut g = self.0.lock().unwrap();
            g.extend_from_slice(buf);
            Ok(buf.len())
        }
        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    #[test]
    fn routes_ndjson_by_svc_field() {
        let raw = Arc::new(Mutex::new(Vec::new()));
        let emitter = MuxEmitter::from_writer(Box::new(SharedBuf(Arc::clone(&raw))));
        let statuses: StatusMap = Arc::new(Mutex::new(HashMap::new()));

        let (tx_hypr, rx_hypr) = mpsc::channel();
        let (tx_sysmon, rx_sysmon) = mpsc::channel();
        let mut slots: HashMap<&'static str, SvcSenderSlot> = HashMap::new();
        slots.insert("hypr", Arc::new(Mutex::new(Some(tx_hypr))));
        slots.insert("sysmon", Arc::new(Mutex::new(Some(tx_sysmon))));

        assert!(route_incoming_line(
            r#"{"svc":"hypr","payload":{"id":7,"cmd":"leds.poll","args":{}}}"#,
            &slots,
            &statuses,
            &emitter,
        ));
        assert!(route_incoming_line(
            r#"{"svc":"sysmon","payload":"mode full"}"#,
            &slots,
            &statuses,
            &emitter,
        ));

        let h_msg = rx_hypr.recv_timeout(Duration::from_millis(200)).unwrap();
        let h_val: JsonValue = serde_json::from_str(&h_msg).unwrap();
        assert_eq!(h_val["cmd"], "leds.poll");
        assert_eq!(h_val["id"], 7);

        let s_msg = rx_sysmon.recv_timeout(Duration::from_millis(200)).unwrap();
        assert_eq!(s_msg, "mode full");
    }

    #[test]
    fn lease_manager_tracks_refcounts_min_interval_and_disconnect_cleanup() {
        let lm = LeaseManager::new();
        let c1 = lm.subscribe(1, "sysmon", 2000);
        assert_eq!(c1.active_count, 1);
        assert_eq!(c1.min_interval_ms, Some(2000));

        let c2 = lm.subscribe(2, "sysmon", 500);
        assert_eq!(c2.active_count, 2);
        assert_eq!(c2.min_interval_ms, Some(500));

        // Client 2 disconnects -> refcount drops to 1, interval reverts to 2000
        let rel2 = lm.release_client(2);
        assert_eq!(rel2.len(), 1);
        assert_eq!(rel2[0].active_count, 1);
        assert_eq!(rel2[0].min_interval_ms, Some(2000));

        // Client 1 disconnects -> refcount drops to 0 (sysmon pauses!)
        let rel1 = lm.release_client(1);
        assert_eq!(rel1.len(), 1);
        assert_eq!(rel1[0].active_count, 0);
        assert_eq!(rel1[0].min_interval_ms, None);
    }

    #[test]
    fn concurrent_mux_emitter_never_interleaves_lines() {
        let raw = Arc::new(Mutex::new(Vec::new()));
        let emitter = MuxEmitter::from_writer(Box::new(SharedBuf(Arc::clone(&raw))));

        let mut threads = Vec::new();
        for t in 0..8 {
            let em = emitter.clone();
            let svc = SERVICE_NAMES[t % SERVICE_NAMES.len()];
            threads.push(thread::spawn(move || {
                for seq in 0..50 {
                    em.emit_value(svc, &json!({ "type": "tick", "t": t, "seq": seq }));
                }
            }));
        }
        for th in threads {
            th.join().unwrap();
        }

        let text = String::from_utf8(raw.lock().unwrap().clone()).unwrap();
        let lines: Vec<&str> = text.lines().collect();
        assert_eq!(lines.len(), 400);
        for line in lines {
            let v: JsonValue = serde_json::from_str(line).expect("no interleaved/corrupt JSON");
            assert!(v.get("svc").and_then(|s| s.as_str()).is_some());
            assert_eq!(v["type"], "tick");
        }
    }

    #[test]
    fn supervisor_recovers_after_panic_with_catch_unwind() {
        let raw = Arc::new(Mutex::new(Vec::new()));
        let emitter = MuxEmitter::from_writer(Box::new(SharedBuf(Arc::clone(&raw))));
        let statuses: StatusMap = Arc::new(Mutex::new(HashMap::new()));
        let slot: SvcSenderSlot = Arc::new(Mutex::new(None));
        let shutdown = Arc::new(AtomicBool::new(false));
        let runs = Arc::new(AtomicUsize::new(0));
        let runs_c = Arc::clone(&runs);

        let handle = spawn_supervised(
            "hypr",
            Arc::clone(&slot),
            Arc::clone(&statuses),
            emitter.clone(),
            Arc::clone(&shutdown),
            Some(Duration::from_millis(20)),
            move |rx, emit, shut| {
                let n = runs_c.fetch_add(1, Ordering::SeqCst);
                if n == 0 {
                    panic!("simulated service crash");
                }
                emit(r#"{"type":"recovered"}"#.to_string());
                while !shut.load(Ordering::Relaxed) {
                    if rx.recv_timeout(Duration::from_millis(20)).is_err() {
                        continue;
                    }
                }
            },
        );

        let mut recovered = false;
        for _ in 0..40 {
            if runs.load(Ordering::SeqCst) >= 2 {
                recovered = true;
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        shutdown.store(true, Ordering::SeqCst);
        if let Ok(mut g) = slot.lock() {
            *g = None;
        }
        handle.join().unwrap();

        assert!(recovered, "supervisor should restart panicked service");
        let st = statuses.lock().unwrap();
        assert_eq!(st["hypr"].restarts, 1);
        assert!(st["hypr"].last_error.contains("simulated service crash"));

        let out = String::from_utf8(raw.lock().unwrap().clone()).unwrap();
        assert!(out.contains("\"type\":\"service_restarted\""));
        assert!(out.contains("\"type\":\"recovered\""));
    }
}
