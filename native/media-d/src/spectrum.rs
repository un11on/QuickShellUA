//! Pure-Rust real-time audio spectrum engine (native PipeWire FFI capture + radix-2 FFT).
//! Shared engine used by `qsua wave` (`wave`) and `qsua media` GPU AudioVisualizer.
//!
//! Uses a lock-free, allocation-free atomic ring buffer (`AtomicRingBuffer`) so the
//! PipeWire RT callback (`PW_STREAM_FLAG_RT_PROCESS`) never locks a mutex or allocates.
//! Falls back to `parec` / `pw-cat` ONLY if `libpipewire-0.3.so.0` is unavailable.

use crate::pw::{self, PwCapture};
use std::f32::consts::PI;
use std::io::Read;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};

pub const SAMPLE_RATE: f32 = 44_100.0;
pub const FFT_SIZE: usize = 1024;

/// Lock-free, allocation-free SPSC ring buffer storing `f32` PCM samples as atomic `u32` bits.
pub struct AtomicRingBuffer {
    data: Box<[AtomicU32]>,
    write_pos: AtomicUsize,
    has_audio: AtomicBool,
}

impl AtomicRingBuffer {
    pub fn new(cap: usize) -> Self {
        let mut v = Vec::with_capacity(cap);
        for _ in 0..cap {
            v.push(AtomicU32::new(0));
        }
        Self {
            data: v.into_boxed_slice(),
            write_pos: AtomicUsize::new(0),
            has_audio: AtomicBool::new(false),
        }
    }

    /// Push little-endian signed 16-bit PCM bytes into the ring buffer.
    /// Wait-free, allocation-free, panic-free (safe for PipeWire RT thread).
    pub fn push_i16_le(&self, bytes: &[u8]) {
        let len = self.data.len();
        if len == 0 || bytes.len() < 2 {
            return;
        }
        let mut pos = self.write_pos.load(Ordering::Relaxed);
        for chunk in bytes.as_chunks::<2>().0 {
            let s = i16::from_le_bytes(*chunk) as f32 / 32768.0;
            self.data[pos].store(s.to_bits(), Ordering::Relaxed);
            pos += 1;
            if pos >= len {
                pos = 0;
            }
        }
        self.write_pos.store(pos, Ordering::Release);
        self.has_audio.store(true, Ordering::Release);
    }

    pub fn copy_latest(&self, out: &mut [f32]) -> bool {
        if !self.has_audio.load(Ordering::Acquire) {
            return false;
        }
        let len = self.data.len();
        let n = out.len().min(len);
        let wp = self.write_pos.load(Ordering::Acquire);
        let start = (wp + len - n) % len;
        if start + n <= len {
            for (dst, src) in out[..n].iter_mut().zip(&self.data[start..start + n]) {
                *dst = f32::from_bits(src.load(Ordering::Relaxed));
            }
        } else {
            let first = len - start;
            for (dst, src) in out[..first].iter_mut().zip(&self.data[start..]) {
                *dst = f32::from_bits(src.load(Ordering::Relaxed));
            }
            for (dst, src) in out[first..n].iter_mut().zip(&self.data[..n - first]) {
                *dst = f32::from_bits(src.load(Ordering::Relaxed));
            }
        }
        true
    }
}

enum CaptureBackend {
    PipeWire(PwCapture),
    Fallback {
        stop: Arc<AtomicBool>,
        child_pid: Arc<Mutex<Option<u32>>>,
        reader_thread: Option<JoinHandle<()>>,
    },
}

pub struct SpectrumEngine {
    ring: Arc<AtomicRingBuffer>,
    backend: Option<CaptureBackend>,
    backend_name: &'static str,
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
    pub fn preferred_backend_name() -> &'static str {
        if pw::is_available() {
            "pipewire-ffi"
        } else {
            "fallback"
        }
    }

    pub fn backend_name(&self) -> &'static str {
        self.backend_name
    }

    pub fn start() -> Self {
        let ring = Arc::new(AtomicRingBuffer::new(FFT_SIZE * 4));

        // Primary: native PipeWire FFI via dlopen("libpipewire-0.3.so.0") — zero child processes!
        let (backend, backend_name) = if let Some(pw_cap) = PwCapture::start(Arc::clone(&ring)) {
            (Some(CaptureBackend::PipeWire(pw_cap)), "pipewire-ffi")
        } else {
            // Fallback ONLY on pure PulseAudio systems without libpipewire-0.3.so.0
            let stop = Arc::new(AtomicBool::new(false));
            let child_pid = Arc::new(Mutex::new(None));
            let ring_c = Arc::clone(&ring);
            let stop_c = Arc::clone(&stop);
            let pid_c = Arc::clone(&child_pid);
            let reader_thread = thread::Builder::new()
                .name("qsua-spectrum-cap".into())
                .spawn(move || fallback_capture_loop(ring_c, stop_c, pid_c))
                .ok();
            (
                Some(CaptureBackend::Fallback {
                    stop,
                    child_pid,
                    reader_thread,
                }),
                "fallback",
            )
        };

        let window: Vec<f32> = (0..FFT_SIZE)
            .map(|i| 0.5 * (1.0 - (2.0 * PI * i as f32 / (FFT_SIZE as f32 - 1.0)).cos()))
            .collect();

        Self {
            ring,
            backend,
            backend_name,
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

        let has_audio = self.ring.copy_latest(&mut self.samples);
        if !has_audio {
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
            let combined = avg * 0.55 + peak_bin * 0.45;
            let tilt = 0.75 + 2.4 * t0.powf(0.85);
            let val = (combined * tilt).powf(0.68);
            *slot = val;
            if val > frame_max {
                frame_max = val;
            }
        }

        let agc_target = frame_max.max(0.06);
        if agc_target > self.agc_peak {
            self.agc_peak = self.agc_peak * 0.75 + agc_target * 0.25;
        } else {
            self.agc_peak = (self.agc_peak * (1.0 - (dt * 1.4).min(0.15))).max(0.06);
        }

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
        if let Some(backend) = self.backend.take() {
            match backend {
                CaptureBackend::PipeWire(pw_cap) => {
                    // Calls pw_thread_loop_stop -> pw_stream_destroy -> pw_thread_loop_destroy
                    drop(pw_cap);
                }
                CaptureBackend::Fallback {
                    stop,
                    child_pid,
                    mut reader_thread,
                } => {
                    stop.store(true, Ordering::SeqCst);
                    if let Ok(mut guard) = child_pid.lock() {
                        if let Some(pid) = guard.take() {
                            unsafe {
                                libc::kill(pid as libc::pid_t, libc::SIGTERM);
                            }
                        }
                    }
                    if let Some(handle) = reader_thread.take() {
                        let _ = handle.join();
                    }
                }
            }
        }
    }
}

fn spawn_capture_child() -> Option<Child> {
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

fn fallback_capture_loop(
    ring: Arc<AtomicRingBuffer>,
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
                    Ok(n) => ring.push_i16_le(&buf[..n]),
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
pub(crate) fn fft_in_place(re: &mut [f32], im: &mut [f32]) {
    let n = re.len();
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pcm_s16le_ring_buffer_feeds_fft_sine_peak() {
        let ring = AtomicRingBuffer::new(FFT_SIZE * 2);
        // Generate 440 Hz sine wave in S16_LE PCM
        let freq = 440.0_f32;
        let mut pcm = Vec::with_capacity(FFT_SIZE * 2);
        for i in 0..FFT_SIZE {
            let s = (2.0 * PI * freq * i as f32 / SAMPLE_RATE).sin();
            let q = (s * 28000.0) as i16;
            pcm.extend_from_slice(&q.to_le_bytes());
        }
        ring.push_i16_le(&pcm);

        let mut samples = vec![0.0_f32; FFT_SIZE];
        assert!(ring.copy_latest(&mut samples));

        let mut re = samples;
        let mut im = vec![0.0_f32; FFT_SIZE];
        fft_in_place(&mut re, &mut im);

        let mut best_bin = 0usize;
        let mut best_mag = 0.0_f32;
        for i in 1..(FFT_SIZE / 2) {
            let m = (re[i] * re[i] + im[i] * im[i]).sqrt();
            if m > best_mag {
                best_mag = m;
                best_bin = i;
            }
        }
        let expected_bin = (freq / (SAMPLE_RATE / FFT_SIZE as f32)).round() as usize; // ~10
        assert!(
            best_bin.abs_diff(expected_bin) <= 1,
            "expected peak near bin {expected_bin}, got {best_bin}"
        );
    }
}
