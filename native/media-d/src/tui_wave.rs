//! Full-featured pure-Rust TUI audio spectrum visualizer (`wave` / `qsua wave`).
//! Zero ncurses dependencies: uses POSIX termios + TIOCGWINSZ + ANSI TrueColor + alternate screen.

use std::env;
use std::fmt::Write as FmtWrite;
use std::fs;
use std::io::{self, Write};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use crate::spectrum::SpectrumEngine;

const SUB_BLOCKS: [char; 9] = [' ', '▁', '▂', '▃', '▄', '▅', '▆', '▇', '█'];

static SHOULD_EXIT: AtomicBool = AtomicBool::new(false);
static RESIZED: AtomicBool = AtomicBool::new(false);
static RELOAD_THEME: AtomicBool = AtomicBool::new(false);

extern "C" fn handle_exit_signal(_: libc::c_int) {
    SHOULD_EXIT.store(true, Ordering::SeqCst);
}

extern "C" fn handle_winch_signal(_: libc::c_int) {
    RESIZED.store(true, Ordering::SeqCst);
}

extern "C" fn handle_theme_signal(_: libc::c_int) {
    RELOAD_THEME.store(true, Ordering::SeqCst);
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Style {
    Bars,
    Mirror,
    Peaks,
}

impl Style {
    fn next(self) -> Self {
        match self {
            Style::Bars => Style::Mirror,
            Style::Mirror => Style::Peaks,
            Style::Peaks => Style::Bars,
        }
    }

    fn label(self) -> &'static str {
        match self {
            Style::Bars => "bars",
            Style::Mirror => "mirror",
            Style::Peaks => "peaks",
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum ColorMode {
    Theme,
    Rainbow,
    Mono,
}

impl ColorMode {
    fn next(self) -> Self {
        match self {
            ColorMode::Theme => ColorMode::Rainbow,
            ColorMode::Rainbow => ColorMode::Mono,
            ColorMode::Mono => ColorMode::Theme,
        }
    }

    fn label(self) -> &'static str {
        match self {
            ColorMode::Theme => "theme",
            ColorMode::Rainbow => "rainbow",
            ColorMode::Mono => "mono",
        }
    }
}

#[derive(Clone, Copy)]
struct Rgb(u8, u8, u8);

impl Rgb {
    fn lerp(a: Rgb, b: Rgb, t: f32) -> Rgb {
        let t = t.clamp(0.0, 1.0);
        let r = (a.0 as f32 + (b.0 as f32 - a.0 as f32) * t).round() as u8;
        let g = (a.1 as f32 + (b.1 as f32 - a.1 as f32) * t).round() as u8;
        let bl = (a.2 as f32 + (b.2 as f32 - a.2 as f32) * t).round() as u8;
        Rgb(r, g, bl)
    }

    fn brighten(self, factor: f32) -> Rgb {
        Rgb(
            ((self.0 as f32 * factor).min(255.0)) as u8,
            ((self.1 as f32 * factor).min(255.0)) as u8,
            ((self.2 as f32 * factor).min(255.0)) as u8,
        )
    }

    fn from_hex(s: &str) -> Option<Rgb> {
        let h = s.trim().trim_start_matches('#');
        if h.len() != 6 {
            return None;
        }
        let r = u8::from_str_radix(&h[0..2], 16).ok()?;
        let g = u8::from_str_radix(&h[2..4], 16).ok()?;
        let b = u8::from_str_radix(&h[4..6], 16).ok()?;
        Some(Rgb(r, g, b))
    }

    fn from_hsv(h: f32, s: f32, v: f32) -> Rgb {
        let h = ((h % 360.0) + 360.0) % 360.0;
        let c = v * s;
        let x = c * (1.0 - ((h / 60.0) % 2.0 - 1.0).abs());
        let m = v - c;
        let (r1, g1, b1) = match h as u32 {
            0..=59 => (c, x, 0.0),
            60..=119 => (x, c, 0.0),
            120..=179 => (0.0, c, x),
            180..=239 => (0.0, x, c),
            240..=299 => (x, 0.0, c),
            _ => (c, 0.0, x),
        };
        Rgb(
            ((r1 + m) * 255.0).round() as u8,
            ((g1 + m) * 255.0).round() as u8,
            ((b1 + m) * 255.0).round() as u8,
        )
    }
}

struct ThemeColors {
    bottom: Rgb,
    mid: Rgb,
    top: Rgb,
    peak: Rgb,
    settings_path: PathBuf,
    cache_hypr_path: PathBuf,
    last_mtime: Option<SystemTime>,
}

impl ThemeColors {
    fn new() -> Self {
        let home = env::var("HOME").unwrap_or_else(|_| "/tmp".into());
        let xdg_cfg = env::var("XDG_CONFIG_HOME")
            .ok()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| format!("{home}/.config"));
        let xdg_cache = env::var("XDG_CACHE_HOME")
            .ok()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| format!("{home}/.cache"));

        let settings_path = env::var("QSUA_CONFIG_DIR")
            .ok()
            .filter(|s| !s.trim().is_empty())
            .map(|d| PathBuf::from(d).join("settings.json"))
            .unwrap_or_else(|| {
                let xdg_decl = PathBuf::from(&xdg_cfg).join("quickshellua").join("settings.json");
                let imm = env::var("QSUA_IMMUTABLE")
                    .map(|v| v.trim() == "1" || v.trim().eq_ignore_ascii_case("true"))
                    .unwrap_or(false);
                if imm || xdg_decl.is_file() {
                    xdg_decl
                } else {
                    PathBuf::from(&xdg_cfg).join("quickshell").join("settings.json")
                }
            });

        let mut tc = Self {
            bottom: Rgb(0x00, 0x99, 0xcc),
            mid: Rgb(0x00, 0xd4, 0xff),
            top: Rgb(0xd8, 0xb4, 0xfe),
            peak: Rgb(0xf8, 0xfa, 0xfc),
            settings_path,
            cache_hypr_path: PathBuf::from(&xdg_cache)
                .join("quickshell-theme")
                .join("hyprland-colors.conf"),
            last_mtime: None,
        };
        tc.reload(true);
        tc
    }

    fn current_mtime(&self) -> Option<SystemTime> {
        let m1 = fs::metadata(&self.settings_path)
            .and_then(|m| m.modified())
            .ok();
        let m2 = fs::metadata(&self.cache_hypr_path)
            .and_then(|m| m.modified())
            .ok();
        match (m1, m2) {
            (Some(a), Some(b)) => Some(a.max(b)),
            (Some(a), None) => Some(a),
            (None, Some(b)) => Some(b),
            (None, None) => None,
        }
    }

    fn reload(&mut self, force: bool) {
        let mtime = self.current_mtime();
        if !force && mtime == self.last_mtime {
            return;
        }
        self.last_mtime = mtime;

        // 1. Try ~/.config/quickshell/settings.json -> Colors.accent & Colors.secondaryAccent
        if let Ok(raw) = fs::read_to_string(&self.settings_path) {
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) {
                let colors = v.get("Colors");
                let accent = colors
                    .and_then(|c| c.get("accent"))
                    .and_then(|s| s.as_str())
                    .and_then(Rgb::from_hex);
                let secondary = colors
                    .and_then(|c| c.get("secondaryAccent"))
                    .and_then(|s| s.as_str())
                    .and_then(Rgb::from_hex);

                if let Some(acc) = accent {
                    let sec = secondary.unwrap_or_else(|| acc.brighten(1.35));
                    self.bottom = Rgb::lerp(acc, Rgb(20, 24, 38), 0.35);
                    self.mid = acc;
                    self.top = sec;
                    self.peak = Rgb::lerp(sec, Rgb(255, 255, 255), 0.45);
                    return;
                }
            }
        }

        // 2. Fallback: ~/.cache/quickshell-theme/hyprland-colors.conf ($qsua_accent = rgb(RRGGBB))
        if let Ok(raw) = fs::read_to_string(&self.cache_hypr_path) {
            let mut acc = None;
            let mut sec = None;
            for line in raw.lines() {
                if line.starts_with("$qsua_accent") {
                    acc = extract_rgb_hex(line);
                } else if line.starts_with("$qsua_secondary") {
                    sec = extract_rgb_hex(line);
                }
            }
            if let Some(a) = acc {
                let s = sec.unwrap_or_else(|| a.brighten(1.35));
                self.bottom = Rgb::lerp(a, Rgb(20, 24, 38), 0.35);
                self.mid = a;
                self.top = s;
                self.peak = Rgb::lerp(s, Rgb(255, 255, 255), 0.45);
            }
        }
    }

    fn gradient(&self, t: f32) -> Rgb {
        let t = t.clamp(0.0, 1.0);
        if t < 0.5 {
            Rgb::lerp(self.bottom, self.mid, t * 2.0)
        } else {
            Rgb::lerp(self.mid, self.top, (t - 0.5) * 2.0)
        }
    }
}

fn extract_rgb_hex(line: &str) -> Option<Rgb> {
    let start = line.find("rgb(")? + 4;
    let end = line[start..].find(')')? + start;
    Rgb::from_hex(&line[start..end])
}

/// RAII terminal state guard: enters alternate screen, hides cursor, enables raw non-blocking stdin,
/// and guarantees full restoration on Drop.
struct TermGuard {
    orig_termios: Option<libc::termios>,
    orig_flags: Option<libc::c_int>,
    is_tty_out: bool,
}

impl TermGuard {
    fn enter() -> Self {
        let is_tty_in = unsafe { libc::isatty(libc::STDIN_FILENO) == 1 };
        let is_tty_out = unsafe { libc::isatty(libc::STDOUT_FILENO) == 1 };

        let mut orig_termios = None;
        let mut orig_flags = None;

        if is_tty_in {
            unsafe {
                let mut tio: libc::termios = std::mem::zeroed();
                if libc::tcgetattr(libc::STDIN_FILENO, &mut tio) == 0 {
                    orig_termios = Some(tio);
                    let mut raw = tio;
                    raw.c_lflag &= !(libc::ICANON | libc::ECHO);
                    raw.c_cc[libc::VMIN] = 0;
                    raw.c_cc[libc::VTIME] = 0;
                    libc::tcsetattr(libc::STDIN_FILENO, libc::TCSANOW, &raw);
                }
                let flags = libc::fcntl(libc::STDIN_FILENO, libc::F_GETFL);
                if flags >= 0 {
                    orig_flags = Some(flags);
                    libc::fcntl(libc::STDIN_FILENO, libc::F_SETFL, flags | libc::O_NONBLOCK);
                }
            }
        }

        if is_tty_out {
            let mut out = io::stdout();
            // Enter alternate screen, hide cursor, clear screen.
            let _ = out.write_all(b"\x1b[?1049h\x1b[?25l\x1b[2J\x1b[H");
            let _ = out.flush();
        }

        Self {
            orig_termios,
            orig_flags,
            is_tty_out,
        }
    }
}

impl Drop for TermGuard {
    fn drop(&mut self) {
        if let Some(flags) = self.orig_flags {
            unsafe {
                libc::fcntl(libc::STDIN_FILENO, libc::F_SETFL, flags);
            }
        }
        if let Some(ref tio) = self.orig_termios {
            unsafe {
                libc::tcsetattr(libc::STDIN_FILENO, libc::TCSANOW, tio);
            }
        }
        if self.is_tty_out {
            let mut out = io::stdout();
            let _ = out.write_all(b"\x1b[0m\x1b[?25h\x1b[?1049l");
            let _ = out.flush();
        }
    }
}

fn query_term_size() -> (usize, usize) {
    unsafe {
        let mut ws: libc::winsize = std::mem::zeroed();
        if libc::ioctl(libc::STDOUT_FILENO, libc::TIOCGWINSZ, &mut ws) == 0
            && ws.ws_col > 0
            && ws.ws_row > 0
        {
            return (ws.ws_col as usize, ws.ws_row as usize);
        }
    }
    let cols = env::var("COLUMNS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(80);
    let rows = env::var("LINES")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(24);
    (cols, rows)
}

fn install_signals() {
    SHOULD_EXIT.store(false, Ordering::SeqCst);
    RESIZED.store(false, Ordering::SeqCst);
    RELOAD_THEME.store(false, Ordering::SeqCst);
    unsafe {
        libc::signal(libc::SIGINT, handle_exit_signal as *const () as usize);
        libc::signal(libc::SIGTERM, handle_exit_signal as *const () as usize);
        libc::signal(libc::SIGWINCH, handle_winch_signal as *const () as usize);
        libc::signal(libc::SIGUSR1, handle_theme_signal as *const () as usize);
        libc::signal(libc::SIGUSR2, handle_theme_signal as *const () as usize);
    }
}

fn print_help() {
    println!("wave — QuickShellUA terminal audio spectrum visualizer");
    println!();
    println!("Usage:");
    println!("  wave [OPTIONS]");
    println!("  qsua wave [OPTIONS]");
    println!();
    println!("Options:");
    println!("  --style <bars|mirror|peaks>  Visualizer style (default: bars)");
    println!("  --fps <N>                    Target frame rate, 10..120 (default: 60)");
    println!("  --bars <N>                   Fixed number of frequency bars (default: auto-fit)");
    println!("  --no-color                   Disable ANSI TrueColor output");
    println!("  -h, --help                   Show this help");
    println!();
    println!("Interactive keys:");
    println!("  s          Switch style (bars -> mirror -> peaks)");
    println!("  c          Switch color mode (theme -> rainbow -> mono)");
    println!("  + / -      Increase / decrease sensitivity (gain)");
    println!("  q / Esc    Quit and restore terminal");
}

struct Config {
    style: Style,
    fps: u32,
    fixed_bars: Option<usize>,
    no_color: bool,
}

fn parse_args(args: &[String]) -> Result<Option<Config>, String> {
    let mut cfg = Config {
        style: Style::Bars,
        fps: 60,
        fixed_bars: None,
        no_color: env::var_os("NO_COLOR").is_some(),
    };

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-h" | "--help" => return Ok(None),
            "--no-color" => {
                cfg.no_color = true;
                i += 1;
            }
            "--style" => {
                let val = args.get(i + 1).ok_or("--style requires a value")?;
                cfg.style = match val.as_str() {
                    "bars" => Style::Bars,
                    "mirror" => Style::Mirror,
                    "peaks" => Style::Peaks,
                    other => return Err(format!("unknown style '{other}' (expected bars|mirror|peaks)")),
                };
                i += 2;
            }
            "--fps" => {
                let val = args.get(i + 1).ok_or("--fps requires a number")?;
                let n: u32 = val.parse().map_err(|_| format!("invalid --fps '{val}'"))?;
                cfg.fps = n.clamp(10, 120);
                i += 2;
            }
            "--bars" => {
                let val = args.get(i + 1).ok_or("--bars requires a number")?;
                let n: usize = val.parse().map_err(|_| format!("invalid --bars '{val}'"))?;
                if n == 0 {
                    return Err("--bars must be >= 1".into());
                }
                cfg.fixed_bars = Some(n);
                i += 2;
            }
            other => {
                return Err(format!("unknown option '{other}'. Run 'wave --help' for usage."));
            }
        }
    }

    Ok(Some(cfg))
}

fn poll_keys(style: &mut Style, color_mode: &mut ColorMode, gain: &mut f32) -> bool {
    let mut buf = [0u8; 32];
    loop {
        let n = unsafe {
            libc::read(
                libc::STDIN_FILENO,
                buf.as_mut_ptr() as *mut libc::c_void,
                buf.len(),
            )
        };
        if n <= 0 {
            break;
        }
        let slice = &buf[..n as usize];
        let mut idx = 0;
        while idx < slice.len() {
            match slice[idx] {
                b'q' | b'Q' | 0x03 => return true, // q or Ctrl+C
                0x1b => {
                    // Bare Esc exits; ignore multi-byte ANSI escape sequences (e.g. arrow keys).
                    if idx + 1 >= slice.len() {
                        return true;
                    }
                    // Skip CSI sequence if present
                    idx += 1;
                    if idx < slice.len() && slice[idx] == b'[' {
                        idx += 1;
                        while idx < slice.len() && !(0x40..=0x7e).contains(&slice[idx]) {
                            idx += 1;
                        }
                    }
                }
                b's' | b'S' => *style = style.next(),
                b'c' | b'C' => *color_mode = color_mode.next(),
                b'+' | b'=' => *gain = (*gain * 1.15).clamp(0.25, 6.0),
                b'-' | b'_' => *gain = (*gain / 1.15).clamp(0.25, 6.0),
                _ => {}
            }
            idx += 1;
        }
    }
    false
}

pub fn run(args: &[String]) -> i32 {
    let cfg = match parse_args(args) {
        Ok(Some(c)) => c,
        Ok(None) => {
            print_help();
            return 0;
        }
        Err(e) => {
            eprintln!("wave: {e}");
            return 2;
        }
    };

    install_signals();

    // Ensure terminal is restored even on panic.
    let prev_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let _ = io::stdout().write_all(b"\x1b[0m\x1b[?25h\x1b[?1049l");
        let _ = io::stdout().flush();
        prev_hook(info);
    }));

    let _guard = TermGuard::enter();
    let mut engine = SpectrumEngine::start();
    let mut theme = ThemeColors::new();

    let mut style = cfg.style;
    let mut color_mode = if cfg.no_color {
        ColorMode::Mono
    } else {
        ColorMode::Theme
    };
    let mut gain: f32 = 1.0;

    let (mut cols, mut rows) = query_term_size();
    let frame_dur = Duration::from_secs_f64(1.0 / cfg.fps as f64);
    let mut last_frame = Instant::now();
    let mut last_theme_check = Instant::now();
    let mut frame_buf = String::with_capacity(32 * 1024);
    let mut stdout = io::stdout();

    while !SHOULD_EXIT.load(Ordering::Relaxed) {
        let frame_start = Instant::now();
        let dt = frame_start.duration_since(last_frame).as_secs_f32();
        last_frame = frame_start;

        if RESIZED.swap(false, Ordering::SeqCst) {
            let (nc, nr) = query_term_size();
            cols = nc;
            rows = nr;
        }

        if RELOAD_THEME.swap(false, Ordering::SeqCst)
            || last_theme_check.elapsed() >= Duration::from_secs(1)
        {
            theme.reload(false);
            last_theme_check = Instant::now();
        }

        if poll_keys(&mut style, &mut color_mode, &mut gain) {
            break;
        }

        let draw_rows = rows.saturating_sub(1).max(1);
        let (num_bars, bar_step, bar_width, left_pad) = compute_layout(cols, cfg.fixed_bars);
        let (bars, peaks) = engine.sample_bars(num_bars, gain, dt);

        render_frame(
            &mut frame_buf,
            cols,
            draw_rows,
            bars,
            peaks,
            bar_step,
            bar_width,
            left_pad,
            style,
            color_mode,
            cfg.no_color,
            &theme,
            gain,
            cfg.fps,
        );

        if stdout.write_all(frame_buf.as_bytes()).is_err() || stdout.flush().is_err() {
            break;
        }

        let elapsed = frame_start.elapsed();
        if elapsed < frame_dur {
            thread::sleep(frame_dur - elapsed);
        }
    }

    0
}

fn compute_layout(cols: usize, fixed_bars: Option<usize>) -> (usize, usize, usize, usize) {
    let usable = cols.max(4);
    if let Some(req) = fixed_bars {
        let n = req.min(usable);
        if n * 2 <= usable {
            let total_w = n * 2 - 1;
            let pad = (usable - total_w) / 2;
            (n, 2, 1, pad)
        } else {
            let pad = (usable - n) / 2;
            (n, 1, 1, pad)
        }
    } else if usable >= 40 {
        // 1-col bar + 1-col gap for clean modern look
        let n = ((usable - 2) / 2).max(8);
        let total_w = n * 2 - 1;
        let pad = (usable.saturating_sub(total_w)) / 2;
        (n, 2, 1, pad)
    } else {
        // Compact solid bars on narrow terminals
        let n = usable.saturating_sub(2).max(4);
        let pad = (usable.saturating_sub(n)) / 2;
        (n, 1, 1, pad)
    }
}

#[allow(clippy::too_many_arguments)]
fn render_frame(
    out: &mut String,
    cols: usize,
    draw_rows: usize,
    bars: &[f32],
    peaks: &[f32],
    bar_step: usize,
    bar_width: usize,
    left_pad: usize,
    style: Style,
    color_mode: ColorMode,
    no_color: bool,
    theme: &ThemeColors,
    gain: f32,
    fps: u32,
) {
    out.clear();
    // Move cursor to top-left (no full-screen clear -> zero flicker).
    out.push_str("\x1b[H");

    let n = bars.len();
    let use_color = !no_color && color_mode != ColorMode::Mono;

    for row in 0..draw_rows {
        let row_from_bottom = draw_rows - 1 - row;
        let y_norm = if draw_rows > 1 {
            row_from_bottom as f32 / (draw_rows - 1) as f32
        } else {
            1.0
        };

        // Left padding
        if left_pad > 0 {
            out.push_str("\x1b[0m");
            for _ in 0..left_pad {
                out.push(' ');
            }
        }

        let mut last_rgb: Option<Rgb> = None;

        for i in 0..n {
            let val = bars[i].clamp(0.0, 1.0);
            let pk = peaks[i].clamp(0.0, 1.0);

            let (ch, is_peak) = match style {
                Style::Bars => {
                    let level = val * draw_rows as f32;
                    let cell = level - row_from_bottom as f32;
                    let idx = if cell <= 0.0 {
                        0
                    } else if cell >= 1.0 {
                        8
                    } else {
                        ((cell * 8.0).round() as usize).clamp(1, 8)
                    };
                    (SUB_BLOCKS[idx], false)
                }
                Style::Peaks => {
                    let level = val * draw_rows as f32;
                    let cell = level - row_from_bottom as f32;
                    let peak_row = ((pk * draw_rows as f32).floor() as usize).min(draw_rows - 1);
                    if cell > 0.0 {
                        let idx = if cell >= 1.0 {
                            8
                        } else {
                            ((cell * 8.0).round() as usize).clamp(1, 8)
                        };
                        (SUB_BLOCKS[idx], false)
                    } else if pk > 0.03 && row_from_bottom == peak_row {
                        ('▁', true)
                    } else {
                        (' ', false)
                    }
                }
                Style::Mirror => {
                    let half = (draw_rows as f32) * 0.5;
                    let center = half;
                    let row_center = row as f32 + 0.5;
                    let dist = (row_center - center).abs();
                    let span = val * half;
                    let cell = span - (dist - 0.5).max(0.0);
                    let idx = if cell <= 0.0 {
                        0
                    } else if cell >= 1.0 {
                        8
                    } else {
                        ((cell * 8.0).round() as usize).clamp(1, 8)
                    };
                    (SUB_BLOCKS[idx], false)
                }
            };

            if ch == ' ' {
                for _ in 0..bar_width {
                    out.push(' ');
                }
            } else {
                if use_color {
                    let rgb = if is_peak {
                        theme.peak
                    } else {
                        match color_mode {
                            ColorMode::Theme => {
                                let grad_t = match style {
                                    Style::Mirror => {
                                        let half = (draw_rows as f32 * 0.5).max(1.0);
                                        ((row as f32 + 0.5 - half).abs() / half).clamp(0.0, 1.0)
                                    }
                                    _ => y_norm,
                                };
                                theme.gradient(grad_t)
                            }
                            ColorMode::Rainbow => {
                                let hue = (i as f32 / n.max(1) as f32) * 300.0 + y_norm * 45.0;
                                Rgb::from_hsv(hue, 0.82, 0.96)
                            }
                            ColorMode::Mono => Rgb(220, 220, 220),
                        }
                    };
                    if last_rgb.map(|p| (p.0, p.1, p.2)) != Some((rgb.0, rgb.1, rgb.2)) {
                        let _ = write!(out, "\x1b[38;2;{};{};{}m", rgb.0, rgb.1, rgb.2);
                        last_rgb = Some(rgb);
                    }
                }
                for _ in 0..bar_width {
                    out.push(ch);
                }
            }

            if i + 1 < n && bar_step > bar_width {
                for _ in 0..(bar_step - bar_width) {
                    out.push(' ');
                }
            }
        }

        // Clear rest of line cleanly
        out.push_str("\x1b[0m\x1b[K\r\n");
    }

    // Compact bottom status line
    let status = format!(
        " wave │ style:{} │ color:{} │ gain:{:.2}x │ {}fps │ s:style c:color +/-:gain q:quit",
        style.label(),
        color_mode.label(),
        gain,
        fps
    );
    if !no_color {
        let _ = write!(
            out,
            "\x1b[38;2;{};{};{}m",
            theme.mid.0, theme.mid.1, theme.mid.2
        );
    }
    let truncated: String = status.chars().take(cols).collect();
    out.push_str(&truncated);
    out.push_str("\x1b[0m\x1b[K");
}
