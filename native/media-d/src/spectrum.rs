//! Pure-Rust real-time audio spectrum engine (PipeWire/PulseAudio monitor capture + radix-2 FFT).
//! Shared engine used by `qsua wave` (`wave`) and available for any future QML/CLI consumers.

use std::f32::consts::PI;
use std::io::Read;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};

pub const SAMPLE_RATE: f32 = 44_100.0;
pub const FFT_SIZE: usize = 1024;

struct RingBuffer {
    data: Vec<f32>,
    write_pos: usize,
    has_audio: bool,
}

impl RingBuffer {
    fn new(cap: usize) -> Self {
        Self {
            data: vec![0.0; cap],
            write_pos: 0,
            has_audio: false,
        }
    }

    fn push_i16_le(&mut self, bytes: &[u8]) {
        let len = self.data.len();
        let mut pos = self.write_pos;
        for chunk in bytes.as_chunks::<2>().0 {
            let s = i16::from_le_bytes(*chunk) as f32 / 32768.0;
            self.data[pos] = s;
            pos += 1;
            if pos >= len {
                pos = 0;
            }
        }
        self.write_pos = pos;
        self.has_audio = true;
    }

    fn copy_latest(&self, out: &mut [f32]) {
        let len = self.data.len();
        let n = out.len().min(len);
        let start = (self.write_pos + len - n) % len;
        if start + n <= len {
            out[..n].copy_from_slice(&self.data[start..start + n]);
        } else {
            let first = len - start;
            out[..first].copy_from_slice(&self.data[start..]);
            out[first..n].copy_from_slice(&self.data[..n - first]);
        }
    }
}

pub struct SpectrumEngine {
    ring: Arc<Mutex<RingBuffer>>,
    stop: Arc<AtomicBool>,
    child_pid: Arc<Mutex<Option<u32>>>,
    reader_thread: Option<JoinHandle<()>>,
    window: Vec<f32>,
    samples: Vec<f32>,
    re: Vec<f32>,
    im: Vec<f32>,
    magnitudes: Vec<f32>,
    bars: Vec<f32>,
    peaks: Vec<f32>,
    peak_vel: Vec<f32>,
    agc_peak: f32,
}

impl SpectrumEngine {
    pub fn start() -> Self {
        let ring = Arc::new(Mutex::new(RingBuffer::new(FFT_SIZE * 4)));
        let stop = Arc::new(AtomicBool::new(false));
        let child_pid = Arc::new(Mutex::new(None));

        let ring_c = Arc::clone(&ring);
        let stop_c = Arc::clone(&stop);
        let pid_c = Arc::clone(&child_pid);

        let reader_thread = thread::Builder::new()
            .name("qsua-spectrum-cap".into())
            .spawn(move || capture_loop(ring_c, stop_c, pid_c))
            .ok();

        let window: Vec<f32> = (0..FFT_SIZE)
            .map(|i| 0.5 * (1.0 - (2.0 * PI * i as f32 / (FFT_SIZE as f32 - 1.0)).cos()))
            .collect();

        Self {
            ring,
            stop,
            child_pid,
            reader_thread,
            window,
            samples: vec![0.0; FFT_SIZE],
            re: vec![0.0; FFT_SIZE],
            im: vec![0.0; FFT_SIZE],
            magnitudes: vec![0.0; FFT_SIZE / 2],
            bars: Vec::new(),
            peaks: Vec::new(),
            peak_vel: Vec::new(),
            agc_peak: 0.15,
        }
    }

    /// Compute smoothed bar heights and falling peak positions, each in `0.0..=1.0`.
    pub fn sample_bars(&mut self, num_bars: usize, gain: f32, dt: f32) -> (&[f32], &[f32]) {
        let n = num_bars.max(1);
        if self.bars.len() != n {
            self.bars.resize(n, 0.0);
            self.peaks.resize(n, 0.0);
            self.peak_vel.resize(n, 0.0);
        }

        let has_audio = {
            if let Ok(guard) = self.ring.lock() {
                guard.copy_latest(&mut self.samples);
                guard.has_audio
            } else {
                false
            }
        };

        if !has_audio {
            // Smoothly decay to zero if capture is still initializing.
            for i in 0..n {
                self.bars[i] *= 0.85;
                self.peaks[i] *= 0.90;
            }
            return (&self.bars, &self.peaks);
        }

        // Apply Hann window and prepare complex buffer.
        for i in 0..FFT_SIZE {
            self.re[i] = self.samples[i] * self.window[i];
            self.im[i] = 0.0;
        }

        fft_in_place(&mut self.re, &mut self.im);

        let half = FFT_SIZE / 2;
        let norm = 2.0 / FFT_SIZE as f32;
        for i in 0..half {
            self.magnitudes[i] = (self.re[i] * self.re[i] + self.im[i] * self.im[i]).sqrt() * norm;
        }

        // Map FFT bins logarithmically from 45 Hz to 16 kHz.
        let min_freq = 45.0_f32;
        let max_freq = 16_000.0_f32;
        let ratio = max_freq / min_freq;
        let bin_hz = SAMPLE_RATE / FFT_SIZE as f32;

        let mut frame_max = 0.001_f32;
        let mut raw = vec![0.0_f32; n];

        for (i, slot) in raw.iter_mut().enumerate().take(n) {
            let t0 = i as f32 / n as f32;
            let t1 = (i + 1) as f32 / n as f32;
            let f0 = min_freq * ratio.powf(t0);
            let f1 = min_freq * ratio.powf(t1);
            let b0 = ((f0 / bin_hz).floor() as usize).clamp(1, half - 1);
            let b1 = ((f1 / bin_hz).ceil() as usize).clamp(b0 + 1, half);

            let mut sum = 0.0_f32;
            let mut peak_bin = 0.0_f32;
            for &m in &self.magnitudes[b0..b1] {
                sum += m;
                if m > peak_bin {
                    peak_bin = m;
                }
            }
            let avg = sum / (b1 - b0) as f32;
            // Blend average + peak for lively response on transients.
            let combined = avg * 0.55 + peak_bin * 0.45;
            // Gentle perceptual treble tilt so highs remain visible alongside bass.
            let tilt = 0.75 + 2.4 * t0.powf(0.85);
            let val = (combined * tilt).powf(0.68);
            *slot = val;
            if val > frame_max {
                frame_max = val;
            }
        }

        // Smooth Automatic Gain Control (AGC) with silence floor.
        let agc_target = frame_max.max(0.06);
        if agc_target > self.agc_peak {
            self.agc_peak = self.agc_peak * 0.75 + agc_target * 0.25;
        } else {
            self.agc_peak = (self.agc_peak * (1.0 - (dt * 1.4).min(0.15))).max(0.06);
        }

        // Light spatial smoothing across neighbors for fluid wave look.
        let dt_clamped = dt.clamp(0.004, 0.1);
        let attack = 1.0 - (-dt_clamped * 34.0).exp();
        let decay = 1.0 - (-dt_clamped * 11.5).exp();

        for i in 0..n {
            let left = if i > 0 { raw[i - 1] } else { raw[i] };
            let right = if i + 1 < n { raw[i + 1] } else { raw[i] };
            let blended = raw[i] * 0.72 + (left + right) * 0.14;
            let target = ((blended / self.agc_peak) * 0.88 * gain).clamp(0.0, 1.0);

            if target > self.bars[i] {
                self.bars[i] += (target - self.bars[i]) * attack;
            } else {
                self.bars[i] += (target - self.bars[i]) * decay;
            }

            // Falling peak-hold caps with gravity.
            if self.bars[i] >= self.peaks[i] {
                self.peaks[i] = self.bars[i];
                self.peak_vel[i] = 0.0;
            } else {
                self.peak_vel[i] += 1.65 * dt_clamped;
                self.peaks[i] = (self.peaks[i] - self.peak_vel[i] * dt_clamped).max(self.bars[i]);
            }
        }

        (&self.bars, &self.peaks)
    }
}

impl Drop for SpectrumEngine {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Ok(mut guard) = self.child_pid.lock() {
            if let Some(pid) = guard.take() {
                unsafe {
                    libc::kill(pid as libc::pid_t, libc::SIGTERM);
                }
            }
        }
        if let Some(handle) = self.reader_thread.take() {
            let _ = handle.join();
        }
    }
}

fn spawn_capture_child() -> Option<Child> {
    // Primary: PipeWire-Pulse monitor capture (works seamlessly with PipeWire & PulseAudio).
    if let Ok(child) = Command::new("parec")
        .args([
            "--device=@DEFAULT_MONITOR@",
            "--format=s16le",
            "--rate=44100",
            "--channels=1",
            "--latency-msec=20",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    {
        return Some(child);
    }

    // Fallback: native PipeWire pw-cat sink loopback capture.
    Command::new("pw-cat")
        .args([
            "--record",
            "--target",
            "@DEFAULT_AUDIO_SINK@",
            "-P",
            "stream.capture.sink=true",
            "--format",
            "s16",
            "--rate",
            "44100",
            "--channels",
            "1",
            "-",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()
}

fn capture_loop(
    ring: Arc<Mutex<RingBuffer>>,
    stop: Arc<AtomicBool>,
    child_pid: Arc<Mutex<Option<u32>>>,
) {
    let mut buf = [0u8; 2048];
    while !stop.load(Ordering::Relaxed) {
        let Some(mut child) = spawn_capture_child() else {
            thread::sleep(std::time::Duration::from_millis(500));
            continue;
        };

        if let Ok(mut g) = child_pid.lock() {
            *g = Some(child.id());
        }

        if let Some(mut stdout) = child.stdout.take() {
            loop {
                if stop.load(Ordering::Relaxed) {
                    break;
                }
                match stdout.read(&mut buf) {
                    Ok(0) => break,
                    Ok(n) => {
                        if let Ok(mut guard) = ring.lock() {
                            guard.push_i16_le(&buf[..n]);
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                    Err(_) => break,
                }
            }
        }

        let _ = child.kill();
        let _ = child.wait();
        if let Ok(mut g) = child_pid.lock() {
            *g = None;
        }

        if !stop.load(Ordering::Relaxed) {
            thread::sleep(std::time::Duration::from_millis(300));
        }
    }
}

/// Iterative radix-2 Cooley-Tukey FFT (in-place). `re.len()` must be a power of two.
fn fft_in_place(re: &mut [f32], im: &mut [f32]) {
    let n = re.len();
    // Bit-reversal permutation
    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }

    // Butterfly stages
    let mut len = 2usize;
    while len <= n {
        let half = len >> 1;
        let ang = -2.0 * PI / len as f32;
        let wlen_re = ang.cos();
        let wlen_im = ang.sin();
        let mut i = 0;
        while i < n {
            let mut w_re = 1.0_f32;
            let mut w_im = 0.0_f32;
            for k in 0..half {
                let u_re = re[i + k];
                let u_im = im[i + k];
                let v_re = re[i + k + half] * w_re - im[i + k + half] * w_im;
                let v_im = re[i + k + half] * w_im + im[i + k + half] * w_re;
                re[i + k] = u_re + v_re;
                im[i + k] = u_im + v_im;
                re[i + k + half] = u_re - v_re;
                im[i + k + half] = u_im - v_im;

                let next_w_re = w_re * wlen_re - w_im * wlen_im;
                let next_w_im = w_re * wlen_im + w_im * wlen_re;
                w_re = next_w_re;
                w_im = next_w_im;
            }
            i += len;
        }
        len <<= 1;
    }
}
