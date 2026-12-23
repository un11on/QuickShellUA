mod lyrics;
mod mpris;
mod pulse;

use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;
use std::io::{self, BufRead, Write};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use zbus::blocking::Connection;

#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
enum OutEvent {
    Snapshot {
        audio: pulse::AudioState,
        media: mpris::MediaState,
    },
    Audio {
        data: pulse::AudioState,
    },
    Media {
        data: mpris::MediaState,
    },
    Lyrics {
        data: lyrics::LyricsResult,
    },
    Reply {
        id: JsonValue,
        ok: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        error: Option<String>,
    },
}

#[derive(Debug, Deserialize)]
struct InCommand {
    #[serde(default)]
    id: JsonValue,
    cmd: String,
    #[serde(default)]
    args: JsonValue,
}

#[derive(Clone)]
struct Emitter {
    out: Arc<Mutex<io::BufWriter<io::Stdout>>>,
}

impl Emitter {
    fn new() -> Self {
        Self {
            out: Arc::new(Mutex::new(io::BufWriter::new(io::stdout()))),
        }
    }
    fn emit(&self, ev: &OutEvent) {
        if let Ok(line) = serde_json::to_string(ev) {
            if let Ok(mut w) = self.out.lock() {
                let _ = w.write_all(line.as_bytes());
                let _ = w.write_all(b"\n");
                let _ = w.flush();
            }
        }
    }
}

fn reply(emitter: &Emitter, id: JsonValue, res: Result<(), String>) {
    match res {
        Ok(()) => emitter.emit(&OutEvent::Reply {
            id,
            ok: true,
            error: None,
        }),
        Err(e) => emitter.emit(&OutEvent::Reply {
            id,
            ok: false,
            error: Some(e),
        }),
    }
}

fn spawn_pulse_watcher(emitter: Emitter) {
    thread::spawn(move || loop {
        let Ok(mut sub) = pulse::PulseClient::connect() else {
            thread::sleep(Duration::from_secs(3));
            continue;
        };
        if sub.subscribe().is_err() {
            thread::sleep(Duration::from_secs(3));
            continue;
        }
        // Block indefinitely on UNIX socket until PipeWire/Pulse pushes an event (0% idle CPU)
        sub.set_read_timeout(None);

        let (tx, rx) = mpsc::channel::<()>();
        let em = emitter.clone();
        let reader_handle = thread::spawn(move || {
            let mut last = pulse::AudioState::default();
            while rx.recv().is_ok() {
                // Coalesce rapid volume slider bursts over 55ms
                let deadline = Instant::now() + Duration::from_millis(55);
                loop {
                    let rem = deadline.saturating_duration_since(Instant::now());
                    if rem.is_zero() {
                        break;
                    }
                    match rx.recv_timeout(rem) {
                        Ok(()) => continue,
                        Err(mpsc::RecvTimeoutError::Timeout) => break,
                        Err(mpsc::RecvTimeoutError::Disconnected) => return,
                    }
                }
                if let Ok(mut q) = pulse::PulseClient::connect() {
                    if let Ok(st) = q.read_state() {
                        if st != last {
                            last = st.clone();
                            em.emit(&OutEvent::Audio { data: st });
                        }
                    }
                }
            }
        });

        while sub.read_packet().is_ok() {
            let _ = tx.send(());
        }
        drop(tx);
        let _ = reader_handle.join();
        thread::sleep(Duration::from_secs(2));
    });
}

fn spawn_mpris_watcher(emitter: Emitter, preferred_bus: Arc<Mutex<String>>) {
    thread::spawn(move || {
        let Ok(conn) = Connection::session() else {
            return;
        };
        let rules = [
            "type='signal',interface='org.freedesktop.DBus',member='NameOwnerChanged'",
            "type='signal',path='/org/mpris/MediaPlayer2',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'",
            "type='signal',path='/org/mpris/MediaPlayer2',interface='org.mpris.MediaPlayer2.Player',member='Seeked'",
        ];
        for rule in rules {
            let _ = conn.call_method(
                Some("org.freedesktop.DBus"),
                "/org/freedesktop/DBus",
                Some("org.freedesktop.DBus"),
                "AddMatch",
                &(rule,),
            );
        }

        let (tx, rx) = mpsc::channel::<()>();
        let em = emitter.clone();
        let pref = preferred_bus.clone();
        thread::spawn(move || {
            let Ok(qconn) = Connection::session() else {
                return;
            };
            let mut last = mpris::MediaState::default();
            while rx.recv().is_ok() {
                let deadline = Instant::now() + Duration::from_millis(80);
                loop {
                    let rem = deadline.saturating_duration_since(Instant::now());
                    if rem.is_zero() {
                        break;
                    }
                    match rx.recv_timeout(rem) {
                        Ok(()) => continue,
                        Err(mpsc::RecvTimeoutError::Timeout) => break,
                        Err(mpsc::RecvTimeoutError::Disconnected) => return,
                    }
                }
                let pbus = pref.lock().map(|s| s.clone()).unwrap_or_default();
                let st = mpris::read_state(&qconn, Some(pbus.as_str()));
                if st != last {
                    last = st.clone();
                    em.emit(&OutEvent::Media { data: st });
                }
            }
        });

        let iter = zbus::blocking::MessageIterator::from(&conn);
        for msg_res in iter {
            let Ok(msg) = msg_res else { continue };
            let hdr = msg.header();
            let path = hdr.path().map(|p| p.as_str()).unwrap_or("");
            let member = hdr.member().map(|m| m.as_str()).unwrap_or("");
            if path == "/org/mpris/MediaPlayer2" {
                let _ = tx.send(());
            } else if member == "NameOwnerChanged" {
                if let Ok((name, _, _)) = msg.body().deserialize::<(String, String, String)>() {
                    if name.starts_with("org.mpris.MediaPlayer2.") {
                        let _ = tx.send(());
                    }
                }
            }
        }
    });
}

pub fn run(_args: &[String]) -> i32 {
    let emitter = Emitter::new();
    let preferred_bus = Arc::new(Mutex::new(String::new()));
    let lyrics_gen = Arc::new(AtomicU64::new(0));

    let session_conn = Connection::session().ok();
    let initial_audio = pulse::PulseClient::connect()
        .and_then(|mut c| c.read_state())
        .unwrap_or_default();
    let initial_media = session_conn
        .as_ref()
        .map(|c| mpris::read_state(c, None))
        .unwrap_or_default();

    emitter.emit(&OutEvent::Snapshot {
        audio: initial_audio,
        media: initial_media,
    });

    spawn_pulse_watcher(emitter.clone());
    spawn_mpris_watcher(emitter.clone(), preferred_bus.clone());

    let stdin = io::stdin();
    for line_res in stdin.lock().lines() {
        let Ok(line) = line_res else { break };
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let cmd: InCommand = match serde_json::from_str(trimmed) {
            Ok(c) => c,
            Err(e) => {
                reply(&emitter, JsonValue::Null, Err(format!("invalid json: {e}")));
                continue;
            }
        };

        let args = &cmd.args;
        match cmd.cmd.as_str() {
            "snapshot" => {
                let a = pulse::PulseClient::connect()
                    .and_then(|mut c| c.read_state())
                    .unwrap_or_default();
                let pbus = preferred_bus.lock().map(|s| s.clone()).unwrap_or_default();
                let m = session_conn
                    .as_ref()
                    .map(|c| mpris::read_state(c, Some(pbus.as_str())))
                    .unwrap_or_default();
                emitter.emit(&OutEvent::Snapshot { audio: a, media: m });
                reply(&emitter, cmd.id, Ok(()));
            }
            "audio.set_sink_volume" => {
                let vol = args.get("volume").and_then(|v| v.as_f64()).unwrap_or(0.5);
                let name = args.get("name").and_then(|v| v.as_str());
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_sink_volume(name, vol)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.toggle_sink_mute" => {
                let name = args.get("name").and_then(|v| v.as_str());
                let muted = args.get("muted").and_then(|v| v.as_bool());
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_sink_mute(name, muted)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.set_source_volume" => {
                let vol = args.get("volume").and_then(|v| v.as_f64()).unwrap_or(0.5);
                let name = args.get("name").and_then(|v| v.as_str());
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_source_volume(name, vol)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.toggle_source_mute" => {
                let name = args.get("name").and_then(|v| v.as_str());
                let muted = args.get("muted").and_then(|v| v.as_bool());
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_source_mute(name, muted)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.set_default_sink" => {
                let name = args.get("name").and_then(|v| v.as_str()).unwrap_or("");
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_default_sink(name)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.set_default_source" => {
                let name = args.get("name").and_then(|v| v.as_str()).unwrap_or("");
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_default_source(name)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.set_stream_volume" => {
                let idx = args.get("index").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
                let vol = args.get("volume").and_then(|v| v.as_f64()).unwrap_or(1.0);
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_stream_volume(idx, vol)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.toggle_stream_mute" => {
                let idx = args.get("index").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
                let muted = args.get("muted").and_then(|v| v.as_bool());
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.set_stream_mute(idx, muted)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "audio.move_stream" => {
                let idx = args.get("index").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
                let sink = args.get("sink").and_then(|v| v.as_str()).unwrap_or("");
                let res = pulse::PulseClient::connect().and_then(|mut c| {
                    c.move_stream(idx, sink)?;
                    if let Ok(st) = c.read_state() {
                        emitter.emit(&OutEvent::Audio { data: st });
                    }
                    Ok(())
                });
                reply(&emitter, cmd.id, res);
            }
            "media.play_pause" => {
                let bus = args.get("busName").and_then(|v| v.as_str());
                let pbus = preferred_bus.lock().map(|s| s.clone()).unwrap_or_default();
                let res = session_conn
                    .as_ref()
                    .ok_or_else(|| "session D-Bus unavailable".to_string())
                    .and_then(|c| mpris::call_simple(c, bus, Some(pbus.as_str()), "PlayPause"));
                reply(&emitter, cmd.id, res);
            }
            "media.next" => {
                let bus = args.get("busName").and_then(|v| v.as_str());
                let pbus = preferred_bus.lock().map(|s| s.clone()).unwrap_or_default();
                let res = session_conn
                    .as_ref()
                    .ok_or_else(|| "session D-Bus unavailable".to_string())
                    .and_then(|c| mpris::call_simple(c, bus, Some(pbus.as_str()), "Next"));
                reply(&emitter, cmd.id, res);
            }
            "media.prev" => {
                let bus = args.get("busName").and_then(|v| v.as_str());
                let pbus = preferred_bus.lock().map(|s| s.clone()).unwrap_or_default();
                let res = session_conn
                    .as_ref()
                    .ok_or_else(|| "session D-Bus unavailable".to_string())
                    .and_then(|c| mpris::call_simple(c, bus, Some(pbus.as_str()), "Previous"));
                reply(&emitter, cmd.id, res);
            }
            "media.seek" => {
                let bus = args.get("busName").and_then(|v| v.as_str());
                let pos = args.get("position").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let pbus = preferred_bus.lock().map(|s| s.clone()).unwrap_or_default();
                let res = session_conn
                    .as_ref()
                    .ok_or_else(|| "session D-Bus unavailable".to_string())
                    .and_then(|c| mpris::seek(c, bus, Some(pbus.as_str()), pos));
                reply(&emitter, cmd.id, res);
            }
            "media.select_player" => {
                let bus = args.get("busName").and_then(|v| v.as_str()).unwrap_or("").to_string();
                if let Ok(mut g) = preferred_bus.lock() {
                    *g = bus.clone();
                }
                if let Some(ref c) = session_conn {
                    emitter.emit(&OutEvent::Media {
                        data: mpris::read_state(c, Some(bus.as_str())),
                    });
                }
                reply(&emitter, cmd.id, Ok(()));
            }
            "media.lyrics" => {
                let q = lyrics::LyricsQuery {
                    key: args.get("key").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    title: args.get("title").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    artist: args.get("artist").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    album: args.get("album").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    duration_sec: args.get("duration").and_then(|v| v.as_f64()).unwrap_or(0.0),
                    url: args.get("url").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    force: args.get("force").and_then(|v| v.as_bool()).unwrap_or(false),
                };
                let gen_id = lyrics_gen.fetch_add(1, Ordering::SeqCst) + 1;
                let em = emitter.clone();
                let lg = lyrics_gen.clone();
                let req_id = cmd.id;
                thread::spawn(move || {
                    if let Some(res) = lyrics::fetch_lyrics(q, gen_id, &lg) {
                        em.emit(&OutEvent::Lyrics { data: res });
                    }
                    reply(&em, req_id, Ok(()));
                });
            }
            other => {
                reply(&emitter, cmd.id, Err(format!("unknown command: {other}")));
            }
        }
    }

    std::process::exit(0);
}
