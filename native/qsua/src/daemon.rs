//! Unified multiplexed background daemon (`qsua daemon`).
//!
//! Runs all 5 background services (`hypr`, `ctrl`, `media`, `sysmon`, `clip`) inside
//! a single OS process over thread-safe NDJSON stdio, with per-service panic isolation
//! (`std::panic::catch_unwind`) and automatic exponential-backoff restart.

use serde::Serialize;
use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::io::{self, BufRead, BufWriter, Write};
use std::panic::{self, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::Duration;

const SERVICE_NAMES: [&str; 5] = ["hypr", "ctrl", "media", "sysmon", "clip"];

/// Thread-safe NDJSON multiplexer writing single atomic lines with `"svc":"<name>"`.
#[derive(Clone)]
pub struct MuxEmitter {
    out: Arc<Mutex<Box<dyn Write + Send>>>,
}

impl MuxEmitter {
    pub fn stdout() -> Self {
        Self::from_writer(Box::new(BufWriter::new(io::stdout())))
    }

    pub fn from_writer(writer: Box<dyn Write + Send>) -> Self {
        Self {
            out: Arc::new(Mutex::new(writer)),
        }
    }

    /// Inject `"svc":"<svc>"` into a JSON object line and flush atomically.
    pub fn emit_json(&self, svc: &str, raw_json: &str) {
        let trimmed = raw_json.trim();
        if trimmed.is_empty() {
            return;
        }
        let line = inject_svc_field(svc, trimmed);
        if let Ok(mut w) = self.out.lock() {
            let _ = w.write_all(line.as_bytes());
            let _ = w.write_all(b"\n");
            let _ = w.flush();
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

                // Install fresh command channel before starting service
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

                // Clear active sender so commands aren't dropped silently into dead rx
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

                // Sleep in short slices so shutdown exits promptly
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

/// Parse one incoming NDJSON command line and route it to the target service.
/// Returns `true` if the daemon should keep running, `false` on `daemon quit`.
pub fn route_incoming_line(
    line: &str,
    slots: &HashMap<&'static str, SvcSenderSlot>,
    statuses: &StatusMap,
    emitter: &MuxEmitter,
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
                let snap = statuses
                    .lock()
                    .map(|m| m.clone())
                    .unwrap_or_default();
                emitter.emit_value(
                    "daemon",
                    &json!({
                        "type": "status",
                        "pid": std::process::id(),
                        "services": snap,
                    }),
                );
            }
            "quit" | "exit" => return false,
            _ => {}
        }
        return true;
    }

    let Some(slot) = slots.get(svc) else {
        return true;
    };

    let msg_line = if let Some(payload) = val.get("payload") {
        match payload {
            JsonValue::String(s) => s.clone(),
            other => serde_json::to_string(other).unwrap_or_default(),
        }
    } else {
        // Flat JSON fallback: forward entire object without requiring explicit "payload"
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

pub fn run(_args: &[String]) -> i32 {
    let emitter = MuxEmitter::stdout();
    let shutdown = Arc::new(AtomicBool::new(false));
    let statuses: StatusMap = Arc::new(Mutex::new(HashMap::new()));
    let mut slots: HashMap<&'static str, SvcSenderSlot> = HashMap::new();
    for name in SERVICE_NAMES {
        slots.insert(name, Arc::new(Mutex::new(None)));
    }

    let mut handles = Vec::with_capacity(SERVICE_NAMES.len());

    handles.push(spawn_supervised(
        "hypr",
        Arc::clone(&slots["hypr"]),
        Arc::clone(&statuses),
        emitter.clone(),
        Arc::clone(&shutdown),
        None,
        hypr_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "ctrl",
        Arc::clone(&slots["ctrl"]),
        Arc::clone(&statuses),
        emitter.clone(),
        Arc::clone(&shutdown),
        None,
        ctrl_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "media",
        Arc::clone(&slots["media"]),
        Arc::clone(&statuses),
        emitter.clone(),
        Arc::clone(&shutdown),
        None,
        media_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "sysmon",
        Arc::clone(&slots["sysmon"]),
        Arc::clone(&statuses),
        emitter.clone(),
        Arc::clone(&shutdown),
        None,
        sysmon_d::run_embedded,
    ));
    handles.push(spawn_supervised(
        "clip",
        Arc::clone(&slots["clip"]),
        Arc::clone(&statuses),
        emitter.clone(),
        Arc::clone(&shutdown),
        None,
        clip_d::run_embedded,
    ));

    emitter.emit_value(
        "daemon",
        &json!({
            "type": "ready",
            "pid": std::process::id(),
            "services": SERVICE_NAMES,
        }),
    );

    // Block on stdin NDJSON commands (0.0% CPU idle); cleanly tear down on EOF
    let stdin = io::stdin();
    for line_res in stdin.lock().lines() {
        let Ok(line) = line_res else { break };
        if !route_incoming_line(&line, &slots, &statuses, &emitter) {
            break;
        }
    }

    // Signal shutdown and close all command channels so embedded services exit cleanly
    shutdown.store(true, Ordering::SeqCst);
    for slot in slots.values() {
        if let Ok(mut g) = slot.lock() {
            *g = None;
        }
    }

    // Give services a brief grace window to remove sockets / drop PipeWire streams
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

        // Wait until second run completes recovery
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
