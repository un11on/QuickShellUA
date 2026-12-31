pub mod dsp;
pub mod lyrics;
mod mpris;
mod pulse;
pub mod pw;
pub mod spectrum;
pub mod tui_wave;

pub fn run_wave(args: &[String]) -> i32 {
    tui_wave::run(args)
}

use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;
use std::io::{self, BufRead, Write};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use zbus::blocking::Connection;

#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
enum OutEvent {
    Snapshot {
        audio: pulse::AudioState,
        media: mpris::MediaState,
        #[serde(rename = "vizBackend")]
        viz_backend: &'static str,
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
    Spectrum {
        bars: Vec<f32>,
        backend: &'static str,
    },
    #[serde(rename = "autoPaused")]
    AutoPaused {
        reason: &'static str,
        count: usize,
    },
    #[serde(rename = "micLevel")]
    MicLevel {
        peak: f32,
        rms: f32,
    },
    #[serde(rename = "voiceCheck")]
    VoiceCheck {
        state: &'static str,
        progress: f32,
    },
    #[serde(rename = "dspState")]
    DspState {
        #[serde(rename = "eqPreset")]
        eq_preset: &'static str,
        #[serde(rename = "eqTargetSink")]
        eq_target_sink: String,
        #[serde(rename = "denoiseEnabled")]
        denoise_enabled: bool,
        #[serde(rename = "denoiseBackend")]
        denoise_backend: &'static str,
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
    sink: Arc<dyn Fn(String) + Send + Sync>,
}

impl Emitter {
    fn new() -> Self {
        let out = Arc::new(Mutex::new(io::BufWriter::new(io::stdout())));
        Self {
            sink: Arc::new(move |line: String| {
                if let Ok(mut w) = out.lock() {
                    let _ = w.write_all(line.as_bytes());
                    let _ = w.write_all(b"\n");
                    let _ = w.flush();
                }
            }),
        }
    }

    fn with_sink(sink: Arc<dyn Fn(String) + Send + Sync>) -> Self {
        Self { sink }
    }

    fn emit(&self, ev: &OutEvent) {
        if let Ok(line) = serde_json::to_string(ev) {
            (self.sink)(line);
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

#[derive(Clone)]
struct VizController {
    inner: Arc<(Mutex<VizState>, Condvar)>,
}

struct VizState {
    subscribers: usize,
    fps: u32,
    bars: usize,
    media_playing: bool,
    has_streams: bool,
    wake_probe: bool,
}

impl VizController {
    fn new(media_playing: bool, has_streams: bool) -> Self {
        Self {
            inner: Arc::new((
                Mutex::new(VizState {
                    subscribers: 0,
                    fps: 60,
                    bars: 32,
                    media_playing,
                    has_streams,
                    wake_probe: false,
                }),
                Condvar::new(),
            )),
        }
    }

    fn subscribe(&self, fps: Option<u32>, bars: Option<usize>, low_power: bool) {
        let (lock, cvar) = &*self.inner;
        if let Ok(mut st) = lock.lock() {
            st.subscribers = st.subscribers.saturating_add(1);
            let default_fps = if low_power { 30 } else { 60 };
            let target_fps = fps.unwrap_or(default_fps).clamp(15, 60);
            st.fps = if low_power { target_fps.min(30) } else { target_fps };
            if let Some(b) = bars {
                st.bars = b.clamp(8, 64);
            }
            st.wake_probe = true;
            cvar.notify_one();
        }
    }

    fn unsubscribe(&self) {
        let (lock, cvar) = &*self.inner;
        if let Ok(mut st) = lock.lock() {
            st.subscribers = st.subscribers.saturating_sub(1);
            cvar.notify_one();
        }
    }

    fn set_media_playing(&self, playing: bool) {
        let (lock, cvar) = &*self.inner;
        if let Ok(mut st) = lock.lock() {
            let became_playing = playing && !st.media_playing;
            st.media_playing = playing;
            if became_playing {
                st.wake_probe = true;
            }
            cvar.notify_one();
        }
    }

    fn set_has_streams(&self, has_streams: bool) {
        let (lock, cvar) = &*self.inner;
        if let Ok(mut st) = lock.lock() {
            let became_active = has_streams && !st.has_streams;
            st.has_streams = has_streams;
            if became_active {
                st.wake_probe = true;
            }
            cvar.notify_one();
        }
    }

    fn spawn_worker(&self, emitter: Emitter) {
        let inner = Arc::clone(&self.inner);
        let _ = thread::Builder::new()
            .name("qsua-viz-stream".into())
            .spawn(move || {
                let (lock, cvar) = &*inner;
                loop {
                    // Sleep on Condvar with 0.0% CPU until we have subscribers and a reason to capture.
                    {
                        let Ok(mut st) = lock.lock() else { return };
                        while st.subscribers == 0
                            || (!st.media_playing && !st.has_streams && !st.wake_probe)
                        {
                            st = match cvar.wait(st) {
                                Ok(g) => g,
                                Err(_) => return,
                            };
                        }
                        st.wake_probe = false;
                    }

                    // Start native PipeWire FFI audio capture (falls back to parec/pw-cat only if libpipewire absent).
                    let mut engine = spectrum::SpectrumEngine::start();
                    let backend_name = engine.backend_name();
                    let mut last_frame = Instant::now();
                    let mut last_signal = Instant::now();

                    loop {
                        let frame_start = Instant::now();
                        let dt = frame_start.duration_since(last_frame).as_secs_f32();
                        last_frame = frame_start;

                        let (active_subs, media_playing, fps, num_bars, woken) = {
                            let Ok(mut st) = lock.lock() else { break };
                            let w = st.wake_probe;
                            st.wake_probe = false;
                            (st.subscribers, st.media_playing, st.fps, st.bars, w)
                        };

                        if active_subs == 0 {
                            break;
                        }
                        if woken {
                            last_signal = Instant::now();
                        }

                        let (bars_slice, _peaks) = engine.sample_bars(num_bars, 1.0, dt);
                        let mut max_val = 0.0_f32;
                        let mut out_bars = Vec::with_capacity(bars_slice.len());
                        for &v in bars_slice {
                            if v > max_val {
                                max_val = v;
                            }
                            out_bars.push((v * 1000.0).round() / 1000.0);
                        }

                        if max_val > 0.008 {
                            last_signal = Instant::now();
                        }

                        emitter.emit(&OutEvent::Spectrum {
                            bars: out_bars,
                            backend: backend_name,
                        });

                        // Strict 0% idle CPU: after >1.5s of silence (or paused media), stop capture and sleep.
                        if last_signal.elapsed() > Duration::from_millis(1500)
                            && (!media_playing || max_val <= 0.002)
                        {
                            // Emit one clean zero frame so UI bars settle to 0.
                            emitter.emit(&OutEvent::Spectrum {
                                bars: vec![0.0; num_bars],
                                backend: backend_name,
                            });
                            break;
                        }

                        let frame_dur = Duration::from_secs_f64(1.0 / fps as f64);
                        let elapsed = frame_start.elapsed();
                        if elapsed < frame_dur {
                            thread::sleep(frame_dur - elapsed);
                        }
                    }
                    // Dropping `engine` here sends SIGTERM + wait() to parec/pw-cat (zero zombies, 0% CPU).
                    drop(engine);
                }
            });
    }
}

#[derive(Debug, Clone)]
struct AutoPauseState {
    on_headphone_disconnect: bool,
    on_lock: bool,
    manual_switch_until: Option<Instant>,
}

impl Default for AutoPauseState {
    fn default() -> Self {
        Self {
            on_headphone_disconnect: true,
            on_lock: true,
            manual_switch_until: None,
        }
    }
}

#[derive(Clone, Default)]
struct AutoPauseController {
    inner: Arc<Mutex<AutoPauseState>>,
}

impl AutoPauseController {
    fn set_config(&self, on_headphone_disconnect: Option<bool>, on_lock: Option<bool>) {
        if let Ok(mut st) = self.inner.lock() {
            if let Some(v) = on_headphone_disconnect {
                st.on_headphone_disconnect = v;
            }
            if let Some(v) = on_lock {
                st.on_lock = v;
            }
        }
    }

    fn mark_manual_switch(&self, window: Duration) {
        if let Ok(mut st) = self.inner.lock() {
            st.manual_switch_until = Some(Instant::now() + window);
        }
    }

    fn should_pause_on_disconnect(&self) -> bool {
        let Ok(st) = self.inner.lock() else {
            return false;
        };
        if !st.on_headphone_disconnect {
            return false;
        }
        if let Some(until) = st.manual_switch_until {
            if Instant::now() < until {
                return false;
            }
        }
        true
    }

    fn should_pause_on_lock(&self) -> bool {
        self.inner.lock().map(|st| st.on_lock).unwrap_or(false)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SinkKind {
    Headphones,
    Speaker,
    Other,
}

pub fn classify_sink(name: &str, description: &str, active_port: &str) -> SinkKind {
    let n = name.to_lowercase();
    let d = description.to_lowercase();
    let p = active_port.to_lowercase();

    if n.starts_with("bluez_output.")
        || n.contains("bluez")
        || n.contains("a2dp")
        || n.contains("headset")
    {
        return SinkKind::Headphones;
    }
    if p.contains("headphone") || p.contains("headset") || p.contains("earphone") {
        return SinkKind::Headphones;
    }
    if p.contains("speaker")
        || n.contains("speaker")
        || d.contains("speaker")
        || d.contains("built-in")
        || d.contains("internal")
        || n.contains("analog-stereo")
        || n.contains("pci-")
    {
        return SinkKind::Speaker;
    }
    SinkKind::Other
}

pub fn should_auto_pause_sink_transition(
    prev: Option<(&str, &str, &str)>,
    curr: Option<(&str, &str, &str)>,
) -> bool {
    let Some((pn, pd, pp)) = prev else {
        return false;
    };
    let Some((cn, cd, cp)) = curr else {
        return false;
    };
    // Switching to/from our virtual EQ sink is never a headphone disconnect!
    if dsp::is_virtual_eq_sink(pn) || dsp::is_virtual_eq_sink(cn) {
        return false;
    }
    if pn == cn && pp == cp {
        return false;
    }
    classify_sink(pn, pd, pp) == SinkKind::Headphones
        && classify_sink(cn, cd, cp) == SinkKind::Speaker
}

fn default_sink_tuple(st: &pulse::AudioState) -> Option<(&str, &str, &str)> {
    st.sinks
        .iter()
        .find(|s| s.is_default || (!st.default_sink.is_empty() && s.name == st.default_sink))
        .map(|s| (s.name.as_str(), s.description.as_str(), s.active_port.as_str()))
}

fn spawn_pulse_watcher(
    emitter: Emitter,
    viz: VizController,
    auto_pause: AutoPauseController,
    eq_ctrl: dsp::EqController,
    denoise_ctrl: dsp::DenoiseController,
    initial_audio: pulse::AudioState,
) {
    thread::spawn(move || {
        let last_shared = Arc::new(Mutex::new(initial_audio));
        loop {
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
            let viz_c = viz.clone();
            let ap = auto_pause.clone();
            let eq_c = eq_ctrl.clone();
            let dn_c = denoise_ctrl.clone();
            let last_ref = last_shared.clone();
            let reader_handle = thread::spawn(move || {
                let mpris_conn = Connection::session().ok();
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
                            viz_c.set_has_streams(!st.streams.is_empty());
                            let mut trigger_pause = false;
                            let mut teardown_eq = false;
                            let mut changed = false;
                            if let Ok(mut last) = last_ref.lock() {
                                if st != *last {
                                    changed = true;
                                    // Case 1: EQ active on Bluetooth/headphone target_physical_sink and that sink vanished!
                                    if let Some(target) = eq_c.target_physical_sink() {
                                        let still_present = st.sinks.iter().any(|s| s.name == target);
                                        if !still_present {
                                            teardown_eq = true;
                                            if classify_sink(&target, "", "") == SinkKind::Headphones
                                                && ap.should_pause_on_disconnect()
                                            {
                                                trigger_pause = true;
                                            }
                                        }
                                    } else if should_auto_pause_sink_transition(
                                        default_sink_tuple(&last),
                                        default_sink_tuple(&st),
                                    ) && ap.should_pause_on_disconnect()
                                    {
                                        trigger_pause = true;
                                    }
                                    *last = st.clone();
                                }
                            }
                            if trigger_pause {
                                if let Some(ref c) = mpris_conn {
                                    let paused = mpris::pause_all_playing(c);
                                    if paused > 0 {
                                        em.emit(&OutEvent::AutoPaused {
                                            reason: "headphone_disconnect",
                                            count: paused,
                                        });
                                    }
                                }
                            }
                            if teardown_eq {
                                eq_c.teardown_without_restore();
                                let (dn_on, dn_be) = dn_c.state();
                                em.emit(&OutEvent::DspState {
                                    eq_preset: eq_c.current_preset().as_str(),
                                    eq_target_sink: String::new(),
                                    denoise_enabled: dn_on,
                                    denoise_backend: dn_be,
                                });
                            }
                            if changed {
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
        }
    });
}

fn spawn_lock_watcher(emitter: Emitter, auto_pause: AutoPauseController) {
    thread::spawn(move || {
        let Ok(sys_conn) = Connection::system() else {
            return;
        };
        let rules = [
            "type='signal',sender='org.freedesktop.login1',interface='org.freedesktop.login1.Session',member='Lock'",
            "type='signal',sender='org.freedesktop.login1',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'",
        ];
        for rule in rules {
            let _ = sys_conn.call_method(
                Some("org.freedesktop.DBus"),
                "/org/freedesktop/DBus",
                Some("org.freedesktop.DBus"),
                "AddMatch",
                &(rule,),
            );
        }

        let session_conn = Connection::session().ok();
        let iter = zbus::blocking::MessageIterator::from(&sys_conn);
        for msg_res in iter {
            let Ok(msg) = msg_res else {
                continue;
            };
            let header = msg.header();
            let iface = header.interface().map(|i| i.as_str()).unwrap_or("");
            let member = header.member().map(|m| m.as_str()).unwrap_or("");

            let mut locked = false;
            if iface == "org.freedesktop.login1.Session" && member == "Lock" {
                locked = true;
            } else if iface == "org.freedesktop.DBus.Properties" && member == "PropertiesChanged" {
                if let Ok((changed_iface, changed_props, _invalidated)) = msg
                    .body()
                    .deserialize::<(
                        String,
                        std::collections::HashMap<String, zbus::zvariant::OwnedValue>,
                        Vec<String>,
                    )>()
                {
                    if changed_iface == "org.freedesktop.login1.Session" {
                        if let Some(v) = changed_props.get("LockedHint") {
                            if bool::try_from(v.clone()).unwrap_or(false) {
                                locked = true;
                            }
                        }
                    }
                }
            }

            if locked && auto_pause.should_pause_on_lock() {
                if let Some(ref c) = session_conn {
                    let paused = mpris::pause_all_playing(c);
                    if paused > 0 {
                        emitter.emit(&OutEvent::AutoPaused {
                            reason: "screen_lock",
                            count: paused,
                        });
                    }
                }
            }
        }
    });
}

fn spawn_mpris_watcher(emitter: Emitter, preferred_bus: Arc<Mutex<String>>, viz: VizController) {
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
        let viz_c = viz.clone();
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
                viz_c.set_media_playing(st.players.iter().any(|p| p.playing));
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

enum PulseTask {
    Snapshot {
        id: JsonValue,
    },
    SetSinkVolume {
        id: JsonValue,
        name: Option<String>,
        volume: f64,
    },
    ToggleSinkMute {
        id: JsonValue,
        name: Option<String>,
        muted: Option<bool>,
    },
    SetSourceVolume {
        id: JsonValue,
        name: Option<String>,
        volume: f64,
    },
    ToggleSourceMute {
        id: JsonValue,
        name: Option<String>,
        muted: Option<bool>,
    },
    SetDefaultSink {
        id: JsonValue,
        name: String,
    },
    SetDefaultSource {
        id: JsonValue,
        name: String,
    },
    SetStreamVolume {
        id: JsonValue,
        index: u32,
        volume: f64,
    },
    ToggleStreamMute {
        id: JsonValue,
        index: u32,
        muted: Option<bool>,
    },
    MoveStream {
        id: JsonValue,
        index: u32,
        sink: String,
        sink_id: Option<u32>,
    },
}

fn spawn_pulse_cmd_worker(
    rx: mpsc::Receiver<PulseTask>,
    emitter: Emitter,
    preferred_bus: Arc<Mutex<String>>,
) {
    thread::spawn(move || {
        let mpris_conn = Connection::session().ok();
        while let Ok(first) = rx.recv() {
            // Drain any additional queued Pulse tasks so repeated read_state() calls coalesce.
            let mut batch = vec![first];
            while let Ok(more) = rx.try_recv() {
                batch.push(more);
            }

            let mut snapshot_ids: Vec<JsonValue> = Vec::new();
            let mut audio_mutated = false;
            let mut client: Option<pulse::PulseClient> = None;

            for task in batch {
                match task {
                    PulseTask::Snapshot { id } => {
                        snapshot_ids.push(id);
                    }
                    PulseTask::SetSinkVolume { id, name, volume } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_sink_volume(name.as_deref(), volume));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::ToggleSinkMute { id, name, muted } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_sink_mute(name.as_deref(), muted));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::SetSourceVolume { id, name, volume } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_source_volume(name.as_deref(), volume));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::ToggleSourceMute { id, name, muted } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_source_mute(name.as_deref(), muted));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::SetDefaultSink { id, name } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_default_sink(&name));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::SetDefaultSource { id, name } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_default_source(&name));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::SetStreamVolume { id, index, volume } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_stream_volume(index, volume));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::ToggleStreamMute { id, index, muted } => {
                        let res = ensure_pulse_client(&mut client)
                            .and_then(|c| c.set_stream_mute(index, muted));
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                    PulseTask::MoveStream {
                        id,
                        index,
                        sink,
                        sink_id,
                    } => {
                        let res = ensure_pulse_client(&mut client).and_then(|c| {
                            if !sink.is_empty() {
                                c.move_stream(index, &sink)
                            } else if let Some(sid) = sink_id {
                                c.move_stream_by_id(index, sid)
                            } else {
                                Err("missing sink or sinkId".to_string())
                            }
                        });
                        if res.is_ok() {
                            audio_mutated = true;
                        } else {
                            client = None;
                        }
                        reply(&emitter, id, res);
                    }
                }
            }

            // Coalesce state read once for the entire drained batch.
            if !snapshot_ids.is_empty() {
                let a = ensure_pulse_client(&mut client)
                    .and_then(|c| c.read_state())
                    .unwrap_or_default();
                let pbus = preferred_bus.lock().map(|s| s.clone()).unwrap_or_default();
                let m = mpris_conn
                    .as_ref()
                    .map(|c| mpris::read_state(c, Some(pbus.as_str())))
                    .unwrap_or_default();
                emitter.emit(&OutEvent::Snapshot {
                    audio: a,
                    media: m,
                    viz_backend: spectrum::SpectrumEngine::preferred_backend_name(),
                });
                for id in snapshot_ids {
                    reply(&emitter, id, Ok(()));
                }
            } else if audio_mutated {
                if let Ok(st) = ensure_pulse_client(&mut client).and_then(|c| c.read_state()) {
                    emitter.emit(&OutEvent::Audio { data: st });
                }
            }
        }
    });
}

fn ensure_pulse_client(slot: &mut Option<pulse::PulseClient>) -> Result<&mut pulse::PulseClient, String> {
    if slot.is_none() {
        *slot = Some(pulse::PulseClient::connect()?);
    }
    slot.as_mut().ok_or_else(|| "pulse client unavailable".to_string())
}

pub fn run(_args: &[String]) -> i32 {
    let (tx, rx) = mpsc::channel::<String>();
    thread::spawn(move || {
        let stdin = io::stdin();
        for line_res in stdin.lock().lines() {
            let Ok(line) = line_res else { break };
            if tx.send(line).is_err() {
                break;
            }
        }
    });
    let shutdown = Arc::new(AtomicBool::new(false));
    run_core(Emitter::new(), rx, shutdown);
    std::process::exit(0);
}

pub fn run_embedded(
    rx: mpsc::Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    run_core(Emitter::with_sink(emit), rx, shutdown);
}

fn run_core(emitter: Emitter, rx: mpsc::Receiver<String>, shutdown: Arc<AtomicBool>) {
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

    let viz = VizController::new(
        initial_media.players.iter().any(|p| p.playing),
        !initial_audio.streams.is_empty(),
    );
    let auto_pause = AutoPauseController::default();
    let eq_ctrl = dsp::EqController::default();
    let denoise_ctrl = dsp::DenoiseController::default();
    let mic_meter = dsp::MicMeterController::default();
    let voice_check = dsp::VoiceCheckController::default();

    emitter.emit(&OutEvent::Snapshot {
        audio: initial_audio.clone(),
        media: initial_media,
        viz_backend: spectrum::SpectrumEngine::preferred_backend_name(),
    });
    let (dn_on, dn_be) = denoise_ctrl.state();
    emitter.emit(&OutEvent::DspState {
        eq_preset: eq_ctrl.current_preset().as_str(),
        eq_target_sink: eq_ctrl.target_physical_sink().unwrap_or_default(),
        denoise_enabled: dn_on,
        denoise_backend: dn_be,
    });

    let (pulse_tx, pulse_rx) = mpsc::channel::<PulseTask>();
    spawn_pulse_cmd_worker(pulse_rx, emitter.clone(), preferred_bus.clone());

    viz.spawn_worker(emitter.clone());
    spawn_pulse_watcher(
        emitter.clone(),
        viz.clone(),
        auto_pause.clone(),
        eq_ctrl.clone(),
        denoise_ctrl.clone(),
        initial_audio,
    );
    spawn_mpris_watcher(emitter.clone(), preferred_bus.clone(), viz.clone());
    spawn_lock_watcher(emitter.clone(), auto_pause.clone());

    for line in rx {
        if shutdown.load(Ordering::Relaxed) {
            break;
        }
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
                if pulse_tx.send(PulseTask::Snapshot { id: cmd.id.clone() }).is_err() {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.set_sink_volume" => {
                let vol = args.get("volume").and_then(|v| v.as_f64()).unwrap_or(0.5);
                let name = args.get("name").and_then(|v| v.as_str()).map(String::from);
                if pulse_tx
                    .send(PulseTask::SetSinkVolume {
                        id: cmd.id.clone(),
                        name,
                        volume: vol,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.toggle_sink_mute" => {
                let name = args.get("name").and_then(|v| v.as_str()).map(String::from);
                let muted = args.get("muted").and_then(|v| v.as_bool());
                if pulse_tx
                    .send(PulseTask::ToggleSinkMute {
                        id: cmd.id.clone(),
                        name,
                        muted,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.set_source_volume" => {
                let vol = args.get("volume").and_then(|v| v.as_f64()).unwrap_or(0.5);
                let name = args.get("name").and_then(|v| v.as_str()).map(String::from);
                if pulse_tx
                    .send(PulseTask::SetSourceVolume {
                        id: cmd.id.clone(),
                        name,
                        volume: vol,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.toggle_source_mute" => {
                let name = args.get("name").and_then(|v| v.as_str()).map(String::from);
                let muted = args.get("muted").and_then(|v| v.as_bool());
                if pulse_tx
                    .send(PulseTask::ToggleSourceMute {
                        id: cmd.id.clone(),
                        name,
                        muted,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.set_default_sink" => {
                let name = args.get("name").and_then(|v| v.as_str()).unwrap_or("").to_string();
                auto_pause.mark_manual_switch(Duration::from_millis(2000));
                if eq_ctrl.is_active() && !dsp::is_virtual_eq_sink(&name) {
                    let eq_c = eq_ctrl.clone();
                    let dn_c = denoise_ctrl.clone();
                    let em = emitter.clone();
                    let req_id = cmd.id;
                    thread::spawn(move || {
                        let res = eq_c.retarget_physical_sink(&name).map(|_| ());
                        let (dn_on, dn_be) = dn_c.state();
                        em.emit(&OutEvent::DspState {
                            eq_preset: eq_c.current_preset().as_str(),
                            eq_target_sink: eq_c.target_physical_sink().unwrap_or_default(),
                            denoise_enabled: dn_on,
                            denoise_backend: dn_be,
                        });
                        reply(&em, req_id, res);
                    });
                } else if pulse_tx
                    .send(PulseTask::SetDefaultSink {
                        id: cmd.id.clone(),
                        name,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.mark_manual_switch" => {
                let ms = args.get("windowMs").and_then(|v| v.as_u64()).unwrap_or(1500).min(5000);
                auto_pause.mark_manual_switch(Duration::from_millis(ms));
                reply(&emitter, cmd.id, Ok(()));
            }
            "audio.set_auto_pause" => {
                let on_disc = args.get("onHeadphoneDisconnect").and_then(|v| v.as_bool());
                let on_lock = args.get("onLock").and_then(|v| v.as_bool());
                auto_pause.set_config(on_disc, on_lock);
                reply(&emitter, cmd.id, Ok(()));
            }
            "audio.eq.set" => {
                let preset = dsp::EqPreset::parse(
                    args.get("preset").and_then(|v| v.as_str()).unwrap_or("flat"),
                );
                auto_pause.mark_manual_switch(Duration::from_millis(2000));
                let eq_c = eq_ctrl.clone();
                let dn_c = denoise_ctrl.clone();
                let em = emitter.clone();
                let req_id = cmd.id;
                thread::spawn(move || {
                    let res = eq_c.set_preset(preset);
                    let (dn_on, dn_be) = dn_c.state();
                    match res {
                        Ok(p) => {
                            em.emit(&OutEvent::DspState {
                                eq_preset: p.as_str(),
                                eq_target_sink: eq_c.target_physical_sink().unwrap_or_default(),
                                denoise_enabled: dn_on,
                                denoise_backend: dn_be,
                            });
                            reply(&em, req_id, Ok(()));
                        }
                        Err(e) => reply(&em, req_id, Err(e)),
                    }
                });
            }
            "audio.denoise.set" => {
                let enabled = args.get("enabled").and_then(|v| v.as_bool()).unwrap_or(false);
                let eq_c = eq_ctrl.clone();
                let dn_c = denoise_ctrl.clone();
                let em = emitter.clone();
                let req_id = cmd.id;
                thread::spawn(move || {
                    let res = dn_c.set_enabled(enabled);
                    match res {
                        Ok((on, be)) => {
                            em.emit(&OutEvent::DspState {
                                eq_preset: eq_c.current_preset().as_str(),
                                eq_target_sink: eq_c.target_physical_sink().unwrap_or_default(),
                                denoise_enabled: on,
                                denoise_backend: be,
                            });
                            reply(&em, req_id, Ok(()));
                        }
                        Err(e) => reply(&em, req_id, Err(e)),
                    }
                });
            }
            "audio.mic_meter" => {
                let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("stop");
                if action == "start" {
                    let em = emitter.clone();
                    mic_meter.start(move |peak, rms| {
                        em.emit(&OutEvent::MicLevel { peak, rms });
                    });
                } else {
                    mic_meter.stop();
                }
                reply(&emitter, cmd.id, Ok(()));
            }
            "audio.voice_check" => {
                let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("start");
                if action == "cancel" || action == "stop" {
                    voice_check.cancel();
                } else {
                    let em = emitter.clone();
                    voice_check.start(move |state, progress| {
                        em.emit(&OutEvent::VoiceCheck { state, progress });
                    });
                }
                reply(&emitter, cmd.id, Ok(()));
            }
            "audio.set_default_source" => {
                let name = args.get("name").and_then(|v| v.as_str()).unwrap_or("").to_string();
                if pulse_tx
                    .send(PulseTask::SetDefaultSource {
                        id: cmd.id.clone(),
                        name,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.set_stream_volume" => {
                let idx = args
                    .get("index")
                    .or_else(|| args.get("id"))
                    .and_then(|v| v.as_u64())
                    .unwrap_or(0) as u32;
                let vol = args.get("volume").and_then(|v| v.as_f64()).unwrap_or(1.0);
                if pulse_tx
                    .send(PulseTask::SetStreamVolume {
                        id: cmd.id.clone(),
                        index: idx,
                        volume: vol,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.toggle_stream_mute" => {
                let idx = args
                    .get("index")
                    .or_else(|| args.get("id"))
                    .and_then(|v| v.as_u64())
                    .unwrap_or(0) as u32;
                let muted = args.get("muted").and_then(|v| v.as_bool());
                if pulse_tx
                    .send(PulseTask::ToggleStreamMute {
                        id: cmd.id.clone(),
                        index: idx,
                        muted,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
            }
            "audio.move_stream" => {
                let idx = args
                    .get("index")
                    .or_else(|| args.get("id"))
                    .and_then(|v| v.as_u64())
                    .unwrap_or(0) as u32;
                let sink = args.get("sink").and_then(|v| v.as_str()).unwrap_or("").to_string();
                let sink_id = args.get("sinkId").and_then(|v| v.as_u64()).map(|v| v as u32);
                if pulse_tx
                    .send(PulseTask::MoveStream {
                        id: cmd.id.clone(),
                        index: idx,
                        sink,
                        sink_id,
                    })
                    .is_err()
                {
                    reply(&emitter, cmd.id, Err("pulse worker stopped".to_string()));
                }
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
                    player: args.get("player").and_then(|v| v.as_str()).unwrap_or("").to_string(),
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
            "viz.subscribe" => {
                let fps = args.get("fps").and_then(|v| v.as_u64()).map(|n| n as u32);
                let bars = args.get("bars").and_then(|v| v.as_u64()).map(|n| n as usize);
                let low_power = args
                    .get("low_power")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                viz.subscribe(fps, bars, low_power);
                reply(&emitter, cmd.id, Ok(()));
            }
            "viz.unsubscribe" => {
                viz.unsubscribe();
                reply(&emitter, cmd.id, Ok(()));
            }
            "sound.play" => {
                let kind = args
                    .get("kind")
                    .and_then(|v| v.as_str())
                    .unwrap_or("timer")
                    .to_string();
                let path = args
                    .get("path")
                    .and_then(|v| v.as_str())
                    .map(str::to_string);
                let em = emitter.clone();
                let req_id = cmd.id;
                thread::spawn(move || {
                    let res = pw::play_sound(&kind, path.as_deref());
                    reply(&em, req_id, res);
                });
            }
            "media.pause_all" => {
                let reason = args.get("reason").and_then(|v| v.as_str()).unwrap_or("screen_lock");
                let allowed = if reason == "screen_lock" {
                    auto_pause.should_pause_on_lock()
                } else {
                    true
                };
                if allowed {
                    if let Some(ref c) = session_conn {
                        let paused = mpris::pause_all_playing(c);
                        if paused > 0 {
                            emitter.emit(&OutEvent::AutoPaused {
                                reason: if reason == "headphone_disconnect" {
                                    "headphone_disconnect"
                                } else {
                                    "screen_lock"
                                },
                                count: paused,
                            });
                        }
                    }
                }
                reply(&emitter, cmd.id, Ok(()));
            }
            other => {
                reply(&emitter, cmd.id, Err(format!("unknown command: {other}")));
            }
        }
    }

    // Ensure any active PipeWire capture/filter nodes are torn down cleanly on exit
    viz.unsubscribe();
    mic_meter.stop();
    voice_check.cancel();
    eq_ctrl.shutdown();
    denoise_ctrl.shutdown();
}

#[cfg(test)]
mod auto_pause_tests {
    use super::*;

    #[test]
    fn bluetooth_to_speaker_triggers_auto_pause() {
        let prev = Some((
            "bluez_output.00_11_22_33_44_55.1",
            "Studio BT Headset",
            "headset-output",
        ));
        let curr = Some((
            "alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink",
            "Built-in Audio Speaker",
            "[Out] Speaker",
        ));
        assert!(should_auto_pause_sink_transition(prev, curr));
    }

    #[test]
    fn wired_headphones_unplug_port_change_triggers_auto_pause() {
        let prev = Some((
            "alsa_output.pci-0000_00_1f.3.analog-stereo",
            "Built-in Audio Analog Stereo",
            "analog-output-headphones",
        ));
        let curr = Some((
            "alsa_output.pci-0000_00_1f.3.analog-stereo",
            "Built-in Audio Analog Stereo",
            "analog-output-speaker",
        ));
        assert!(should_auto_pause_sink_transition(prev, curr));
    }

    #[test]
    fn speaker_to_headphones_or_same_sink_does_not_pause() {
        let spk = Some((
            "alsa_output.pci-0000_00_1f.3.analog-stereo",
            "Built-in Audio Speaker",
            "analog-output-speaker",
        ));
        let bt = Some((
            "bluez_output.00_11_22_33_44_55.1",
            "Studio BT Headset",
            "headset-output",
        ));
        assert!(!should_auto_pause_sink_transition(spk, bt));
        assert!(!should_auto_pause_sink_transition(bt, bt));
        assert!(!should_auto_pause_sink_transition(None, spk));
    }

    #[test]
    fn manual_switch_window_suppresses_auto_pause() {
        let ctrl = AutoPauseController::default();
        assert!(ctrl.should_pause_on_disconnect());
        ctrl.mark_manual_switch(Duration::from_millis(1500));
        assert!(!ctrl.should_pause_on_disconnect());
        ctrl.set_config(Some(false), Some(false));
        assert!(!ctrl.should_pause_on_lock());
    }
}
