use crate::pulse;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

pub const EQ_SINK_NAME: &str = "qsua_eq_sink";
pub const EQ_PLAYBACK_NAME: &str = "qsua_eq_playback";
pub const DENOISE_SOURCE_NAME: &str = "qsua_denoise_source";

pub fn is_virtual_eq_sink(name: &str) -> bool {
    let n = name.trim().to_lowercase();
    n == EQ_SINK_NAME || n.starts_with("qsua_eq") || n.starts_with("quickshellua_eq")
}

pub fn is_eq_playback_stream(name: &str, app_name: &str) -> bool {
    let n = name.trim().to_lowercase();
    let a = app_name.trim().to_lowercase();
    n == EQ_PLAYBACK_NAME
        || n.contains("qsua_eq")
        || n.contains("quickshellua eq")
        || a.contains("quickshellua eq")
}

fn runtime_dir() -> PathBuf {
    if let Ok(rt) = std::env::var("XDG_RUNTIME_DIR") {
        let p = PathBuf::from(rt).join("qsua");
        let _ = fs::create_dir_all(&p);
        return p;
    }
    let uid = unsafe { libc::getuid() };
    let p = PathBuf::from(format!("/run/user/{uid}/qsua"));
    let _ = fs::create_dir_all(&p);
    p
}

fn kill_child(child: &mut Child) {
    let _ = child.kill();
    let _ = child.wait();
}

// ============================================================================
// 1. PipeWire Equalizer (Flat / Bass Boost / Voice / Night) — 0% idle at Flat
// ============================================================================

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EqPreset {
    Flat,
    Bass,
    Voice,
    Night,
}

impl EqPreset {
    pub fn parse(s: &str) -> Self {
        match s.trim().to_lowercase().as_str() {
            "bass" | "bass_boost" | "bassboost" => Self::Bass,
            "voice" | "vocal" => Self::Voice,
            "night" | "late_night" => Self::Night,
            _ => Self::Flat,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Flat => "flat",
            Self::Bass => "bass",
            Self::Voice => "voice",
            Self::Night => "night",
        }
    }
}

pub fn generate_eq_config(preset: EqPreset, target_physical_sink: Option<&str>) -> Option<String> {
    let (desc, nodes, links) = match preset {
        EqPreset::Flat => return None,
        EqPreset::Bass => (
            "QuickShellUA EQ (Bass Boost)",
            r#"
            { type = builtin name = eq_pre label = bq_highshelf control = { "Freq" = 20.0 "Q" = 0.7 "Gain" = -3.0 } }
            { type = builtin name = eq_low label = bq_lowshelf  control = { "Freq" = 80.0 "Q" = 0.7 "Gain" = 4.5 } }
            { type = builtin name = eq_mid label = bq_peaking   control = { "Freq" = 250.0 "Q" = 1.0 "Gain" = -1.0 } }"#,
            r#"
            { output = "eq_pre:Out" input = "eq_low:In" }
            { output = "eq_low:Out" input = "eq_mid:In" }"#,
        ),
        EqPreset::Voice => (
            "QuickShellUA EQ (Voice)",
            r#"
            { type = builtin name = eq_hp  label = bq_highpass control = { "Freq" = 90.0 "Q" = 0.707 } }
            { type = builtin name = eq_vox label = bq_peaking  control = { "Freq" = 2500.0 "Q" = 1.2 "Gain" = 3.5 } }"#,
            r#"
            { output = "eq_hp:Out" input = "eq_vox:In" }"#,
        ),
        EqPreset::Night => (
            "QuickShellUA EQ (Night)",
            r#"
            { type = builtin name = eq_sub  label = bq_lowshelf  control = { "Freq" = 60.0 "Q" = 0.7 "Gain" = -5.0 } }
            { type = builtin name = eq_high label = bq_highshelf control = { "Freq" = 8000.0 "Q" = 0.7 "Gain" = -3.0 } }"#,
            r#"
            { output = "eq_sub:Out" input = "eq_high:In" }"#,
        ),
    };

    let target_line = match target_physical_sink
        .map(str::trim)
        .filter(|s| !s.is_empty() && !is_virtual_eq_sink(s))
    {
        Some(t) => format!(
            "\n          target.object  = \"{}\"",
            t.replace('\\', "\\\\").replace('"', "\\\"")
        ),
        None => String::new(),
    };

    Some(format!(
        r#"context.properties = {{
    log.level = 0
}}
context.spa-libs = {{
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
}}
context.modules = [
    {{ name = libpipewire-module-protocol-native }}
    {{ name = libpipewire-module-client-node }}
    {{ name = libpipewire-module-adapter }}
    {{ name = libpipewire-module-filter-chain
      args = {{
        node.description = "{desc}"
        media.name       = "{desc}"
        filter.graph = {{
          nodes = [{nodes}
          ]
          links = [{links}
          ]
        }}
        audio.channels = 2
        audio.position = [ FL FR ]
        capture.props = {{
          node.name   = "{EQ_SINK_NAME}"
          media.class = Audio/Sink
        }}
        playback.props = {{
          node.name      = "{EQ_PLAYBACK_NAME}"
          node.passive   = true
          audio.position = [ FL FR ]{target_line}
        }}
      }}
    }}
]
"#
    ))
}

struct EqInner {
    preset: EqPreset,
    child: Option<Child>,
    conf_path: Option<PathBuf>,
    target_physical_sink: Option<String>,
}

#[derive(Clone)]
pub struct EqController {
    inner: Arc<Mutex<EqInner>>,
}

impl Default for EqController {
    fn default() -> Self {
        Self {
            inner: Arc::new(Mutex::new(EqInner {
                preset: EqPreset::Flat,
                child: None,
                conf_path: None,
                target_physical_sink: None,
            })),
        }
    }
}

impl EqController {
    pub fn current_preset(&self) -> EqPreset {
        self.inner.lock().map(|g| g.preset).unwrap_or(EqPreset::Flat)
    }

    pub fn is_active(&self) -> bool {
        self.current_preset() != EqPreset::Flat
    }

    pub fn target_physical_sink(&self) -> Option<String> {
        self.inner
            .lock()
            .ok()
            .and_then(|g| g.target_physical_sink.clone())
    }

    fn resolve_physical_sink(current_saved: Option<&str>) -> Option<String> {
        let Ok(mut pc) = pulse::PulseClient::connect() else {
            return current_saved
                .filter(|s| !s.is_empty() && !is_virtual_eq_sink(s))
                .map(str::to_string);
        };
        let Ok(st) = pc.read_state() else {
            return current_saved
                .filter(|s| !s.is_empty() && !is_virtual_eq_sink(s))
                .map(str::to_string);
        };
        // If we already have a saved physical sink and it still exists, keep it (Bass -> Voice -> Night).
        if let Some(saved) = current_saved.filter(|s| !s.is_empty() && !is_virtual_eq_sink(s)) {
            if st.sinks.iter().any(|s| s.name == saved) {
                return Some(saved.to_string());
            }
        }
        // Otherwise capture current physical default sink (never virtual EQ).
        if !st.default_sink.is_empty() && !is_virtual_eq_sink(&st.default_sink) {
            return Some(st.default_sink);
        }
        st.sinks
            .into_iter()
            .find(|s| !is_virtual_eq_sink(&s.name))
            .map(|s| s.name)
    }

    fn spawn_and_route(
        &self,
        preset: EqPreset,
        target_sink: Option<String>,
    ) -> Result<EqPreset, String> {
        let Some(conf_text) = generate_eq_config(preset, target_sink.as_deref()) else {
            return Ok(EqPreset::Flat);
        };

        let conf_path = runtime_dir().join("eq_filter.conf");
        fs::write(&conf_path, conf_text).map_err(|e| format!("write eq conf: {e}"))?;

        let child = Command::new("pipewire")
            .arg("-c")
            .arg(&conf_path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("spawn pipewire eq: {e}"))?;

        {
            let mut g = self.inner.lock().map_err(|_| "eq lock poisoned".to_string())?;
            g.child = Some(child);
            g.conf_path = Some(conf_path);
            g.preset = preset;
            g.target_physical_sink = target_sink.clone();
        }

        // Wait for qsua_eq_sink to register, pin qsua_eq_playback strictly to target_physical_sink,
        // then make qsua_eq_sink default and move user streams (never EQ's own stream!) onto EQ.
        let mut routed = false;
        for _ in 0..20 {
            thread::sleep(Duration::from_millis(75));
            let Ok(mut pc) = pulse::PulseClient::connect() else {
                continue;
            };
            let Ok(st) = pc.read_state() else {
                continue;
            };
            if !st.sinks.iter().any(|s| s.name == EQ_SINK_NAME) {
                continue;
            }
            if let Some(ref phys) = target_sink {
                for stream in &st.streams {
                    if is_eq_playback_stream(&stream.name, &stream.app_name) {
                        let _ = pc.move_stream(stream.index, phys);
                    }
                }
            }
            let _ = pc.set_default_sink(EQ_SINK_NAME);
            for stream in &st.streams {
                if !is_eq_playback_stream(&stream.name, &stream.app_name) {
                    let _ = pc.move_stream(stream.index, EQ_SINK_NAME);
                }
            }
            routed = true;
            break;
        }
        // Extra safety pass after 120ms in case WirePlumber spawned qsua_eq_playback slightly later
        if routed {
            if let Some(ref phys) = target_sink {
                thread::sleep(Duration::from_millis(120));
                if let Ok(mut pc) = pulse::PulseClient::connect() {
                    if let Ok(st) = pc.read_state() {
                        for stream in &st.streams {
                            if is_eq_playback_stream(&stream.name, &stream.app_name) {
                                let _ = pc.move_stream(stream.index, phys);
                            }
                        }
                    }
                }
            }
        }

        Ok(preset)
    }

    pub fn set_preset(&self, preset: EqPreset) -> Result<EqPreset, String> {
        let (prev_target, prev_child, prev_conf) = {
            let mut g = self.inner.lock().map_err(|_| "eq lock poisoned".to_string())?;
            if preset == EqPreset::Flat {
                let target = g.target_physical_sink.take();
                let ch = g.child.take();
                let cf = g.conf_path.take();
                g.preset = EqPreset::Flat;
                (target, ch, cf)
            } else {
                let target = Self::resolve_physical_sink(g.target_physical_sink.as_deref());
                g.target_physical_sink = target.clone();
                let ch = g.child.take();
                let cf = g.conf_path.take();
                (target, ch, cf)
            }
        };

        if preset == EqPreset::Flat {
            // 1. FIRST restore default sink & move all user streams back to target_physical_sink
            if let Some(ref orig) = prev_target {
                if let Ok(mut pc) = pulse::PulseClient::connect() {
                    if let Ok(st) = pc.read_state() {
                        if st.sinks.iter().any(|s| s.name == *orig) {
                            let _ = pc.set_default_sink(orig);
                            for stream in &st.streams {
                                if !is_eq_playback_stream(&stream.name, &stream.app_name) {
                                    let _ = pc.move_stream(stream.index, orig);
                                }
                            }
                        }
                    }
                }
            }
            // 2. ONLY AFTER streams are safely back on target_physical_sink, stop filter-chain
            if let Some(mut ch) = prev_child {
                kill_child(&mut ch);
            }
            if let Some(p) = prev_conf {
                let _ = fs::remove_file(p);
            }
            return Ok(EqPreset::Flat);
        }

        // Switching Flat -> preset or preset A -> preset B: stop old filter-chain first
        if let Some(mut ch) = prev_child {
            kill_child(&mut ch);
        }
        if let Some(p) = prev_conf {
            let _ = fs::remove_file(p);
        }

        self.spawn_and_route(preset, prev_target)
    }

    /// Retargets an active EQ filter-chain to a newly selected physical sink without disabling EQ.
    /// Returns Ok(true) if EQ was active and retargeted, Ok(false) if EQ is Flat or sink is virtual.
    pub fn retarget_physical_sink(&self, new_physical_sink: &str) -> Result<bool, String> {
        let trimmed = new_physical_sink.trim();
        if trimmed.is_empty() || is_virtual_eq_sink(trimmed) {
            return Ok(false);
        }
        let (preset, prev_child, prev_conf) = {
            let mut g = self.inner.lock().map_err(|_| "eq lock poisoned".to_string())?;
            if g.preset == EqPreset::Flat {
                return Ok(false);
            }
            g.target_physical_sink = Some(trimmed.to_string());
            (g.preset, g.child.take(), g.conf_path.take())
        };
        if let Some(mut ch) = prev_child {
            kill_child(&mut ch);
        }
        if let Some(p) = prev_conf {
            let _ = fs::remove_file(p);
        }
        self.spawn_and_route(preset, Some(trimmed.to_string()))?;
        Ok(true)
    }

    /// Tears down EQ immediately without restoring a vanished sink (e.g. when BT headphones disconnect).
    pub fn teardown_without_restore(&self) {
        let (prev_child, prev_conf) = {
            let Ok(mut g) = self.inner.lock() else { return };
            g.preset = EqPreset::Flat;
            g.target_physical_sink = None;
            (g.child.take(), g.conf_path.take())
        };
        if let Some(mut ch) = prev_child {
            kill_child(&mut ch);
        }
        if let Some(p) = prev_conf {
            let _ = fs::remove_file(p);
        }
    }

    pub fn shutdown(&self) {
        let _ = self.set_preset(EqPreset::Flat);
    }
}

// ============================================================================
// 2. Noise Suppression Controller (RNNoise LADSPA if present, else builtin PW)
// ============================================================================

pub fn find_rnnoise_ladspa() -> Option<PathBuf> {
    let candidates = [
        "/usr/lib/ladspa/librnnoise_ladspa.so",
        "/usr/lib64/ladspa/librnnoise_ladspa.so",
        "/usr/local/lib/ladspa/librnnoise_ladspa.so",
    ];
    for c in candidates {
        let p = Path::new(c);
        if p.exists() {
            return Some(p.to_path_buf());
        }
    }
    None
}

pub fn generate_denoise_config(rnnoise_path: Option<&Path>) -> String {
    let (desc, nodes, links) = if let Some(path) = rnnoise_path {
        let plugin = path.to_string_lossy();
        (
            "QuickShellUA Clean Mic (RNNoise)",
            format!(
                r#"
            {{ type = ladspa name = rnnoise plugin = "{plugin}" label = noise_suppressor_mono control = {{ "VAD Threshold (%)" = 50.0 }} }}"#
            ),
            String::new(),
        )
    } else {
        (
            "QuickShellUA Clean Mic (Filter)",
            r#"
            { type = builtin name = mic_hp  label = bq_highpass control = { "Freq" = 85.0 "Q" = 0.707 } }
            { type = builtin name = mic_lp  label = bq_lowpass  control = { "Freq" = 12000.0 "Q" = 0.707 } }
            { type = builtin name = mic_vox label = bq_peaking  control = { "Freq" = 3000.0 "Q" = 1.0 "Gain" = 1.5 } }"#
                .to_string(),
            r#"
            { output = "mic_hp:Out" input = "mic_lp:In" }
            { output = "mic_lp:Out" input = "mic_vox:In" }"#
                .to_string(),
        )
    };

    format!(
        r#"context.properties = {{
    log.level = 0
}}
context.spa-libs = {{
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
}}
context.modules = [
    {{ name = libpipewire-module-protocol-native }}
    {{ name = libpipewire-module-client-node }}
    {{ name = libpipewire-module-adapter }}
    {{ name = libpipewire-module-filter-chain
      args = {{
        node.description = "{desc}"
        media.name       = "{desc}"
        filter.graph = {{
          nodes = [{nodes}
          ]
          links = [{links}
          ]
        }}
        audio.rate     = 48000
        audio.channels = 1
        audio.position = [ MONO ]
        capture.props = {{
          node.name    = "qsua_denoise_capture"
          node.passive = true
        }}
        playback.props = {{
          node.name   = "{DENOISE_SOURCE_NAME}"
          media.class = Audio/Source
        }}
      }}
    }}
]
"#
    )
}

struct DenoiseInner {
    enabled: bool,
    backend: &'static str,
    child: Option<Child>,
    conf_path: Option<PathBuf>,
    saved_source: Option<String>,
}

#[derive(Clone)]
pub struct DenoiseController {
    inner: Arc<Mutex<DenoiseInner>>,
}

impl Default for DenoiseController {
    fn default() -> Self {
        let backend = if find_rnnoise_ladspa().is_some() {
            "rnnoise"
        } else {
            "builtin"
        };
        Self {
            inner: Arc::new(Mutex::new(DenoiseInner {
                enabled: false,
                backend,
                child: None,
                conf_path: None,
                saved_source: None,
            })),
        }
    }
}

impl DenoiseController {
    pub fn state(&self) -> (bool, &'static str) {
        self.inner
            .lock()
            .map(|g| (g.enabled, g.backend))
            .unwrap_or((false, "builtin"))
    }

    pub fn set_enabled(&self, enabled: bool) -> Result<(bool, &'static str), String> {
        let mut g = self
            .inner
            .lock()
            .map_err(|_| "denoise lock poisoned".to_string())?;

        if !enabled {
            if let Some(mut ch) = g.child.take() {
                kill_child(&mut ch);
            }
            if let Some(p) = g.conf_path.take() {
                let _ = fs::remove_file(p);
            }
            g.enabled = false;
            if let Some(orig) = g.saved_source.take() {
                if let Ok(mut pc) = pulse::PulseClient::connect() {
                    let _ = pc.set_default_source(&orig);
                }
            }
            return Ok((false, g.backend));
        }

        if g.enabled && g.child.is_some() {
            return Ok((true, g.backend));
        }

        if g.saved_source.is_none() {
            if let Ok(mut pc) = pulse::PulseClient::connect() {
                if let Ok(st) = pc.read_state() {
                    if !st.default_source.is_empty() && st.default_source != DENOISE_SOURCE_NAME {
                        g.saved_source = Some(st.default_source);
                    }
                }
            }
        }

        let rnnoise = find_rnnoise_ladspa();
        let backend = if rnnoise.is_some() { "rnnoise" } else { "builtin" };
        let conf_text = generate_denoise_config(rnnoise.as_deref());
        let conf_path = runtime_dir().join("denoise_filter.conf");
        fs::write(&conf_path, conf_text).map_err(|e| format!("write denoise conf: {e}"))?;

        let child = Command::new("pipewire")
            .arg("-c")
            .arg(&conf_path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("spawn pipewire denoise: {e}"))?;

        g.child = Some(child);
        g.conf_path = Some(conf_path);
        g.enabled = true;
        g.backend = backend;
        drop(g);

        for _ in 0..15 {
            thread::sleep(Duration::from_millis(80));
            if let Ok(mut pc) = pulse::PulseClient::connect() {
                if pc.set_default_source(DENOISE_SOURCE_NAME).is_ok() {
                    break;
                }
            }
        }

        Ok((true, backend))
    }

    pub fn shutdown(&self) {
        let _ = self.set_enabled(false);
    }
}

// ============================================================================
// 3. On-Demand Mic Peak Meter (15-20 Hz RMS/Peak, strict 0.0% idle when stopped)
// ============================================================================

#[allow(clippy::chunks_exact_to_as_chunks)]
pub fn compute_pcm16_peak_rms(buf: &[u8]) -> (f32, f32) {
    let samples = buf.len() / 2;
    if samples == 0 {
        return (0.0, 0.0);
    }
    let mut peak: f32 = 0.0;
    let mut sum_sq: f64 = 0.0;
    for chunk in buf.chunks_exact(2) {
        let s = i16::from_le_bytes([chunk[0], chunk[1]]) as f32 / 32768.0;
        let a = s.abs();
        if a > peak {
            peak = a;
        }
        sum_sq += (s as f64) * (s as f64);
    }
    let rms = ((sum_sq / samples as f64).sqrt() as f32).clamp(0.0, 1.0);
    (peak.clamp(0.0, 1.0), rms)
}

#[derive(Clone, Default)]
pub struct MicMeterController {
    active: Arc<AtomicBool>,
    child_pid: Arc<Mutex<Option<u32>>>,
}

impl MicMeterController {
    pub fn start<F>(&self, emit: F)
    where
        F: Fn(f32, f32) + Send + Sync + 'static,
    {
        if self.active.swap(true, Ordering::SeqCst) {
            return;
        }
        let active = self.active.clone();
        let pid_slot = self.child_pid.clone();

        thread::spawn(move || {
            let child_res = Command::new("pw-record")
                .args(["--format=s16", "--rate=16000", "--channels=1", "-"])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .spawn();

            let Ok(mut child) = child_res else {
                active.store(false, Ordering::SeqCst);
                emit(0.0, 0.0);
                return;
            };

            if let Ok(mut g) = pid_slot.lock() {
                *g = Some(child.id());
            }

            // 800 samples * 2 bytes = 1600 bytes @ 16kHz = 50ms per frame (20 Hz)
            let mut buf = [0u8; 1600];
            let started = Instant::now();
            let safety_timeout = Duration::from_secs(120);

            if let Some(mut stdout) = child.stdout.take() {
                while active.load(Ordering::SeqCst) && started.elapsed() < safety_timeout {
                    if stdout.read_exact(&mut buf).is_err() {
                        break;
                    }
                    let (peak, rms) = compute_pcm16_peak_rms(&buf);
                    emit(peak, rms);
                }
            }

            kill_child(&mut child);
            if let Ok(mut g) = pid_slot.lock() {
                *g = None;
            }
            active.store(false, Ordering::SeqCst);
            emit(0.0, 0.0);
        });
    }

    pub fn stop(&self) {
        self.active.store(false, Ordering::SeqCst);
        if let Ok(mut g) = self.child_pid.lock() {
            if let Some(pid) = g.take() {
                unsafe {
                    libc::kill(pid as libc::pid_t, libc::SIGTERM);
                }
            }
        }
    }

    pub fn is_running(&self) -> bool {
        self.active.load(Ordering::SeqCst)
    }
}

// ============================================================================
// 4. Voice Check (2.8s record -> playback -> auto-delete WAV)
// ============================================================================

#[derive(Clone, Default)]
pub struct VoiceCheckController {
    running: Arc<AtomicBool>,
    cancel: Arc<AtomicBool>,
    child_pid: Arc<Mutex<Option<u32>>>,
}

impl VoiceCheckController {
    pub fn start<F>(&self, emit: F) -> bool
    where
        F: Fn(&'static str, f32) + Send + Sync + 'static,
    {
        if self.running.swap(true, Ordering::SeqCst) {
            return false;
        }
        self.cancel.store(false, Ordering::SeqCst);
        let running = self.running.clone();
        let cancel = self.cancel.clone();
        let pid_slot = self.child_pid.clone();

        thread::spawn(move || {
            let wav_path = runtime_dir().join("voice_check.wav");
            let _ = fs::remove_file(&wav_path);

            emit("recording", 0.0);
            let rec_res = Command::new("pw-record")
                .args(["--format=s16", "--rate=48000", "--channels=1"])
                .arg(&wav_path)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn();

            let Ok(mut rec) = rec_res else {
                running.store(false, Ordering::SeqCst);
                emit("idle", 0.0);
                return;
            };

            if let Ok(mut g) = pid_slot.lock() {
                *g = Some(rec.id());
            }

            let total_ms = 2800u64;
            let step_ms = 140u64;
            let mut elapsed = 0u64;
            while elapsed < total_ms && !cancel.load(Ordering::SeqCst) {
                thread::sleep(Duration::from_millis(step_ms));
                elapsed += step_ms;
                let p = (elapsed as f32 / total_ms as f32).clamp(0.0, 1.0);
                emit("recording", p);
            }

            // Send SIGINT so pw-record flushes WAV header cleanly
            unsafe {
                libc::kill(rec.id() as libc::pid_t, libc::SIGINT);
            }
            for _ in 0..10 {
                if let Ok(Some(_)) = rec.try_wait() {
                    break;
                }
                thread::sleep(Duration::from_millis(30));
            }
            kill_child(&mut rec);
            if let Ok(mut g) = pid_slot.lock() {
                *g = None;
            }

            if !cancel.load(Ordering::SeqCst) && wav_path.exists() {
                emit("playing", 0.0);
                if let Ok(mut play) = Command::new("pw-play")
                    .arg(&wav_path)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn()
                {
                    if let Ok(mut g) = pid_slot.lock() {
                        *g = Some(play.id());
                    }
                    let play_start = Instant::now();
                    while !cancel.load(Ordering::SeqCst) {
                        if let Ok(Some(_)) = play.try_wait() {
                            break;
                        }
                        let p = (play_start.elapsed().as_secs_f32() / 2.8).clamp(0.0, 1.0);
                        emit("playing", p);
                        thread::sleep(Duration::from_millis(120));
                    }
                    kill_child(&mut play);
                    if let Ok(mut g) = pid_slot.lock() {
                        *g = None;
                    }
                }
            }

            let _ = fs::remove_file(&wav_path);
            running.store(false, Ordering::SeqCst);
            emit("idle", 0.0);
        });

        true
    }

    pub fn cancel(&self) {
        self.cancel.store(true, Ordering::SeqCst);
        if let Ok(mut g) = self.child_pid.lock() {
            if let Some(pid) = g.take() {
                unsafe {
                    libc::kill(pid as libc::pid_t, libc::SIGTERM);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn eq_config_is_none_for_flat_and_valid_for_presets() {
        assert!(generate_eq_config(EqPreset::Flat, Some("bluez_output.00_A4.1")).is_none());

        let bass = generate_eq_config(EqPreset::Bass, Some("bluez_output.00_A4.1")).unwrap();
        assert!(bass.contains("bq_lowshelf"));
        assert!(bass.contains("bq_peaking"));
        assert!(bass.contains(EQ_SINK_NAME));
        assert!(bass.contains("target.object  = \"bluez_output.00_A4.1\""));
        assert!(!bass.contains("audio.rate"));
        assert!(!bass.contains("media.role"));

        // Virtual EQ sink must never be written as target.object (prevents routing loops)
        let no_loop = generate_eq_config(EqPreset::Voice, Some(EQ_SINK_NAME)).unwrap();
        assert!(!no_loop.contains("target.object"));
        assert!(no_loop.contains("bq_highpass"));
        assert!(no_loop.contains("2500.0"));

        let night = generate_eq_config(EqPreset::Night, None).unwrap();
        assert!(night.contains("-5.0"));
        assert!(night.contains("8000.0"));
    }

    #[test]
    fn virtual_eq_sink_and_playback_stream_detection() {
        assert!(is_virtual_eq_sink("qsua_eq_sink"));
        assert!(is_virtual_eq_sink("quickshellua_eq"));
        assert!(!is_virtual_eq_sink("bluez_output.00_11_22_33_44_55.1"));
        assert!(is_eq_playback_stream("qsua_eq_playback", "PipeWire"));
        assert!(is_eq_playback_stream("Playback", "QuickShellUA EQ (Bass Boost)"));
        assert!(!is_eq_playback_stream("Zen", "Zen Browser"));
    }

    #[test]
    fn denoise_config_supports_rnnoise_and_builtin_fallback() {
        let builtin = generate_denoise_config(None);
        assert!(builtin.contains("bq_highpass"));
        assert!(builtin.contains("85.0"));
        assert!(builtin.contains(DENOISE_SOURCE_NAME));

        let rn = generate_denoise_config(Some(Path::new("/usr/lib/ladspa/librnnoise_ladspa.so")));
        assert!(rn.contains("noise_suppressor_mono"));
        assert!(rn.contains("librnnoise_ladspa.so"));
    }

    #[test]
    fn pcm16_peak_rms_computes_silence_and_full_scale() {
        let zeros = [0u8; 32];
        assert_eq!(compute_pcm16_peak_rms(&zeros), (0.0, 0.0));

        let mut loud = Vec::new();
        for _ in 0..16 {
            loud.extend_from_slice(&(16384i16).to_le_bytes());
        }
        let (peak, rms) = compute_pcm16_peak_rms(&loud);
        assert!((peak - 0.5).abs() < 0.01);
        assert!((rms - 0.5).abs() < 0.01);
    }
}
