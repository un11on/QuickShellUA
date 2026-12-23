use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use image::{GenericImageView, Rgb, RgbImage};
use rayon::prelude::*;
use serde::Serialize;
use std::env;
use std::fs;
use std::io::BufWriter;
use std::path::{Path, PathBuf};
use std::process::{self, Command};
use std::time::UNIX_EPOCH;

const MAX_SCAN_FILES: usize = 2000;
const DEFAULT_THUMB_WIDTH: u32 = 560;
const JPEG_QUALITY: u8 = 82;

#[derive(Serialize)]
struct WallpaperEntry {
    name: String,
    path: String,
    thumb: String,
    width: u32,
    height: u32,
    format: String,
    #[serde(rename = "sizeBytes")]
    size_bytes: u64,
}

#[derive(Serialize)]
struct ApplyResult {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    applied: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Serialize)]
struct PaletteResult {
    ok: bool,
    mode: String,
    background: String,
    surface: String,
    accent: String,
    #[serde(rename = "secondaryAccent")]
    secondary_accent: String,
    text: String,
    #[serde(rename = "secondaryText")]
    secondary_text: String,
    border: String,
    success: String,
    warning: String,
    error: String,
    #[serde(rename = "syncedTargets")]
    synced_targets: Vec<String>,
}

fn expand_tilde(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if trimmed == "~" {
        if let Ok(home) = env::var("HOME") {
            return PathBuf::from(home);
        }
    } else if let Some(rest) = trimmed.strip_prefix("~/") {
        if let Ok(home) = env::var("HOME") {
            return PathBuf::from(home).join(rest);
        }
    }
    PathBuf::from(trimmed)
}

fn default_cache_dir() -> PathBuf {
    if let Ok(xdg) = env::var("XDG_CACHE_HOME") {
        if !xdg.trim().is_empty() {
            return PathBuf::from(xdg).join("quickshell-wallpapers");
        }
    }
    if let Ok(home) = env::var("HOME") {
        return PathBuf::from(home).join(".cache").join("quickshell-wallpapers");
    }
    PathBuf::from("/tmp/quickshell-wallpapers")
}

fn fnv1a_64(data: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf29ce484222325;
    for &b in data {
        hash ^= b as u64;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    hash
}

fn ext_format(path: &Path) -> Option<&'static str> {
    let ext = path.extension()?.to_str()?.to_ascii_lowercase();
    match ext.as_str() {
        "png" => Some("PNG"),
        "jpg" | "jpeg" => Some("JPEG"),
        "webp" => Some("WEBP"),
        "bmp" => Some("BMP"),
        "avif" => Some("AVIF"),
        _ => None,
    }
}

fn generate_thumb_rust(src: &Path, dst: &Path, thumb_width: u32) -> Result<(), String> {
    let img = image::open(src).map_err(|e| format!("decode failed: {e}"))?;
    let (w, h) = img.dimensions();
    if w == 0 || h == 0 {
        return Err("zero dimensions".to_string());
    }
    let resized = if w > thumb_width {
        let new_h = ((h as u64 * thumb_width as u64) / w as u64).max(1) as u32;
        img.resize_exact(thumb_width, new_h, FilterType::Triangle)
    } else {
        img
    };
    let rgb = resized.to_rgb8();

    let tmp_path = dst.with_extension(format!("tmp.{}.jpg", process::id()));
    let file = fs::File::create(&tmp_path).map_err(|e| format!("create tmp failed: {e}"))?;
    let mut writer = BufWriter::new(file);
    let mut enc = JpegEncoder::new_with_quality(&mut writer, JPEG_QUALITY);
    enc.encode_image(&rgb).map_err(|e| format!("encode failed: {e}"))?;
    drop(writer);
    fs::rename(&tmp_path, dst).map_err(|e| {
        let _ = fs::remove_file(&tmp_path);
        format!("rename failed: {e}")
    })?;
    Ok(())
}

fn generate_thumb_magick(src: &Path, dst: &Path, thumb_width: u32) -> Result<(), String> {
    let tmp_path = dst.with_extension(format!("tmp.{}.jpg", process::id()));
    let status = Command::new("magick")
        .arg(src)
        .args([
            "-auto-orient",
            "-thumbnail",
            &format!("{thumb_width}x>"),
            "-quality",
            &JPEG_QUALITY.to_string(),
        ])
        .arg(&tmp_path)
        .status()
        .map_err(|e| format!("magick spawn failed: {e}"))?;
    if !status.success() {
        let _ = fs::remove_file(&tmp_path);
        return Err("magick failed".to_string());
    }
    fs::rename(&tmp_path, dst).map_err(|e| {
        let _ = fs::remove_file(&tmp_path);
        format!("rename failed: {e}")
    })?;
    Ok(())
}

fn cmd_scan(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage: wall-ctl scan <dir> [--thumb-width 560] [--cache-dir <path>]");
        return 2;
    }

    let mut dir_arg: Option<String> = None;
    let mut thumb_width: u32 = DEFAULT_THUMB_WIDTH;
    let mut cache_dir: PathBuf = default_cache_dir();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--thumb-width" => {
                i += 1;
                if i < args.len() {
                    if let Ok(v) = args[i].parse::<u32>() {
                        thumb_width = v.clamp(120, 2048);
                    }
                }
            }
            "--cache-dir" => {
                i += 1;
                if i < args.len() {
                    cache_dir = expand_tilde(&args[i]);
                }
            }
            s if !s.starts_with('-') && dir_arg.is_none() => {
                dir_arg = Some(s.to_string());
            }
            _ => {}
        }
        i += 1;
    }

    let dir_raw = match dir_arg {
        Some(d) => d,
        None => {
            eprintln!("wall-ctl scan: missing directory argument");
            return 2;
        }
    };

    let expanded = expand_tilde(&dir_raw);
    let canonical = match fs::canonicalize(&expanded) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("wall-ctl scan: cannot open directory '{}': {}", expanded.display(), e);
            return 1;
        }
    };
    if !canonical.is_dir() {
        eprintln!("wall-ctl scan: '{}' is not a directory", canonical.display());
        return 2;
    }

    if let Err(e) = fs::create_dir_all(&cache_dir) {
        eprintln!("wall-ctl scan: cannot create cache dir '{}': {}", cache_dir.display(), e);
        return 1;
    }

    let rd = match fs::read_dir(&canonical) {
        Ok(r) => r,
        Err(e) => {
            eprintln!("wall-ctl scan: cannot read directory '{}': {}", canonical.display(), e);
            return 3;
        }
    };

    let mut candidates: Vec<(PathBuf, String, &'static str, u64, u128)> = Vec::new();
    for entry in rd.flatten() {
        let path = entry.path();
        let meta = match fs::metadata(&path) {
            Ok(m) => m,
            Err(_) => continue,
        };
        if !meta.is_file() || meta.len() == 0 {
            continue;
        }
        let fmt = match ext_format(&path) {
            Some(f) => f,
            None => continue,
        };
        let name = match path.file_name().and_then(|n| n.to_str()) {
            Some(n) => n.to_string(),
            None => continue,
        };
        let mtime_ns = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        candidates.push((path, name, fmt, meta.len(), mtime_ns));
        if candidates.len() >= MAX_SCAN_FILES {
            break;
        }
    }

    let mut entries: Vec<WallpaperEntry> = candidates
        .into_par_iter()
        .filter_map(|(path, name, fmt, size_bytes, mtime_ns)| {
            let path_str = path.to_string_lossy().into_owned();
            let key = format!("{path_str}\0{mtime_ns}\0{size_bytes}\0{thumb_width}");
            let hash = fnv1a_64(key.as_bytes());
            let thumb_path = cache_dir.join(format!("{hash:016x}.jpg"));

            let (width, height) = match imagesize::size(&path) {
                Ok(dim) => (dim.width as u32, dim.height as u32),
                Err(_) => (0, 0),
            };

            let thumb_str = if thumb_path.is_file() {
                thumb_path.to_string_lossy().into_owned()
            } else {
                let res = if fmt == "AVIF" {
                    generate_thumb_magick(&path, &thumb_path, thumb_width)
                } else {
                    generate_thumb_rust(&path, &thumb_path, thumb_width)
                        .or_else(|_| generate_thumb_magick(&path, &thumb_path, thumb_width))
                };
                match res {
                    Ok(()) => thumb_path.to_string_lossy().into_owned(),
                    Err(_) => {
                        // If both header probe and decode failed, skip corrupt file
                        if width == 0 || height == 0 {
                            return None;
                        }
                        path_str.clone()
                    }
                }
            };

            Some(WallpaperEntry {
                name,
                path: path_str,
                thumb: thumb_str,
                width,
                height,
                format: fmt.to_string(),
                size_bytes,
            })
        })
        .collect();

    entries.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));

    match serde_json::to_string(&entries) {
        Ok(json) => {
            println!("{json}");
            0
        }
        Err(e) => {
            eprintln!("wall-ctl scan: JSON serialization failed: {e}");
            1
        }
    }
}

fn query_hyprland_monitors() -> Result<Vec<(String, u32, u32)>, String> {
    let out = Command::new("hyprctl")
        .args(["monitors", "-j"])
        .output()
        .map_err(|e| format!("failed to run hyprctl: {e}"))?;
    if !out.status.success() {
        return Err("hyprctl monitors -j failed".to_string());
    }
    let val: serde_json::Value =
        serde_json::from_slice(&out.stdout).map_err(|e| format!("invalid hyprctl JSON: {e}"))?;
    let arr = val.as_array().ok_or("monitors JSON is not an array")?;
    let mut res = Vec::new();
    for m in arr {
        if let Some(name) = m.get("name").and_then(|v| v.as_str()) {
            let w = m.get("width").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
            let h = m.get("height").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
            res.push((name.to_string(), w, h));
        }
    }
    Ok(res)
}

fn prepare_mode_image(
    src: &Path,
    cache_dir: &Path,
    mon: &str,
    mode: &str,
    mw: u32,
    mh: u32,
) -> Result<PathBuf, String> {
    fs::create_dir_all(cache_dir).map_err(|e| format!("mkdir cache failed: {e}"))?;
    let safe_mon: String = mon
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
        .collect();
    let out_path = cache_dir.join(format!("{mode}-{safe_mon}.jpg"));

    let img = image::open(src).map_err(|e| format!("failed to decode wallpaper: {e}"))?;
    let canvas: RgbImage = if mode == "stretch" {
        img.resize_exact(mw.max(1), mh.max(1), FilterType::Lanczos3).to_rgb8()
    } else {
        // center: place unscaled image centered on a black canvas of monitor size
        let rgb = img.to_rgb8();
        let (iw, ih) = rgb.dimensions();
        let mut bg = RgbImage::from_pixel(mw.max(1), mh.max(1), Rgb([0, 0, 0]));
        let src_x = if iw > mw { (iw - mw) / 2 } else { 0 };
        let src_y = if ih > mh { (ih - mh) / 2 } else { 0 };
        let dst_x = if mw > iw { (mw - iw) / 2 } else { 0 };
        let dst_y = if mh > ih { (mh - ih) / 2 } else { 0 };
        let copy_w = iw.min(mw);
        let copy_h = ih.min(mh);
        for y in 0..copy_h {
            for x in 0..copy_w {
                bg.put_pixel(dst_x + x, dst_y + y, *rgb.get_pixel(src_x + x, src_y + y));
            }
        }
        bg
    };

    let tmp = out_path.with_extension(format!("tmp.{}.jpg", process::id()));
    let file = fs::File::create(&tmp).map_err(|e| format!("create tmp failed: {e}"))?;
    let mut writer = BufWriter::new(file);
    let mut enc = JpegEncoder::new_with_quality(&mut writer, 92);
    enc.encode_image(&canvas).map_err(|e| format!("encode failed: {e}"))?;
    drop(writer);
    fs::rename(&tmp, &out_path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("rename failed: {e}")
    })?;
    Ok(out_path)
}

fn print_apply_err(msg: &str, code: i32) -> i32 {
    let res = ApplyResult {
        ok: false,
        applied: None,
        error: Some(msg.to_string()),
    };
    if let Ok(j) = serde_json::to_string(&res) {
        println!("{j}");
    }
    eprintln!("{msg}");
    code
}

fn cmd_apply(args: &[String]) -> i32 {
    let mut path_arg: Option<String> = None;
    let mut monitor_arg: String = "All".to_string();
    let mut mode_arg: String = "fill".to_string();
    let mut cache_dir: PathBuf = default_cache_dir();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--path" => {
                i += 1;
                if i < args.len() {
                    path_arg = Some(args[i].clone());
                }
            }
            "--monitor" => {
                i += 1;
                if i < args.len() {
                    monitor_arg = args[i].clone();
                }
            }
            "--mode" => {
                i += 1;
                if i < args.len() {
                    mode_arg = args[i].to_ascii_lowercase();
                }
            }
            "--cache-dir" => {
                i += 1;
                if i < args.len() {
                    cache_dir = expand_tilde(&args[i]);
                }
            }
            _ => {}
        }
        i += 1;
    }

    let raw_path = match path_arg {
        Some(p) if !p.trim().is_empty() => p,
        _ => return print_apply_err("missing --path", 2),
    };
    let src_path = expand_tilde(&raw_path);
    if !src_path.is_file() {
        return print_apply_err(&format!("file not found: {}", src_path.display()), 44);
    }
    let src_str = src_path.to_string_lossy().into_owned();
    if src_str.contains(',') {
        return print_apply_err("wallpaper path cannot contain comma", 2);
    }

    let mode = match mode_arg.as_str() {
        "fill" | "fit" | "stretch" | "center" => mode_arg.as_str(),
        _ => "fill",
    };

    let all_monitors = match query_hyprland_monitors() {
        Ok(m) => m,
        Err(e) => return print_apply_err(&e, 1),
    };

    let targets: Vec<(String, u32, u32)> = if monitor_arg.eq_ignore_ascii_case("all") {
        all_monitors
    } else {
        all_monitors
            .into_iter()
            .filter(|(n, _, _)| n == &monitor_arg)
            .collect()
    };

    if targets.is_empty() {
        return print_apply_err("no matching monitors found", 1);
    }

    let mut applied = Vec::new();
    for (mon, mw, mh) in targets {
        let (apply_path, fit_arg) = if mode == "center" || mode == "stretch" {
            if mw == 0 || mh == 0 {
                return print_apply_err(&format!("missing monitor size for {mon}"), 1);
            }
            match prepare_mode_image(&src_path, &cache_dir, &mon, mode, mw, mh) {
                Ok(p) => (p.to_string_lossy().into_owned(), "cover"),
                Err(e) => return print_apply_err(&e, 1),
            }
        } else {
            let fit = if mode == "fit" { "contain" } else { "cover" };
            (src_str.clone(), fit)
        };

        let spec = format!("{mon},{apply_path},{fit_arg}");
        let out = Command::new("hyprctl")
            .args(["hyprpaper", "wallpaper", &spec])
            .output();
        match out {
            Ok(o) if o.status.success() => applied.push(mon),
            Ok(o) => {
                let err = String::from_utf8_lossy(&o.stderr).trim().to_string();
                let msg = if err.is_empty() {
                    String::from_utf8_lossy(&o.stdout).trim().to_string()
                } else {
                    err
                };
                return print_apply_err(
                    &format!("hyprctl hyprpaper failed: {msg}"),
                    o.status.code().unwrap_or(1),
                );
            }
            Err(e) => return print_apply_err(&format!("failed to run hyprctl: {e}"), 1),
        }
    }

    let res = ApplyResult {
        ok: true,
        applied: Some(applied),
        error: None,
    };
    println!("{}", serde_json::to_string(&res).unwrap_or_else(|_| "{\"ok\":true}".to_string()));
    0
}

fn rgb_to_hsl(r: u8, g: u8, b: u8) -> (f64, f64, f64) {
    let rf = r as f64 / 255.0;
    let gf = g as f64 / 255.0;
    let bf = b as f64 / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    let l = (max + min) * 0.5;
    let d = max - min;
    if d < 1e-6 {
        return (0.0, 0.0, l);
    }
    let s = if l > 0.5 { d / (2.0 - max - min) } else { d / (max + min) };
    let mut h = if (max - rf).abs() < 1e-6 {
        (gf - bf) / d + if gf < bf { 6.0 } else { 0.0 }
    } else if (max - gf).abs() < 1e-6 {
        (bf - rf) / d + 2.0
    } else {
        (rf - gf) / d + 4.0
    };
    h *= 60.0;
    (h, s, l)
}

fn hue_to_rgb(p: f64, q: f64, mut t: f64) -> f64 {
    if t < 0.0 { t += 1.0; }
    if t > 1.0 { t -= 1.0; }
    if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t; }
    if t < 0.5 { return q; }
    if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0; }
    p
}

fn hsl_to_rgb(h: f64, s: f64, l: f64) -> (u8, u8, u8) {
    let h_norm = ((h % 360.0) + 360.0) % 360.0 / 360.0;
    let s = s.clamp(0.0, 1.0);
    let l = l.clamp(0.0, 1.0);
    if s < 1e-6 {
        let v = (l * 255.0).round().clamp(0.0, 255.0) as u8;
        return (v, v, v);
    }
    let q = if l < 0.5 { l * (1.0 + s) } else { l + s - l * s };
    let p = 2.0 * l - q;
    let r = (hue_to_rgb(p, q, h_norm + 1.0 / 3.0) * 255.0).round().clamp(0.0, 255.0) as u8;
    let g = (hue_to_rgb(p, q, h_norm) * 255.0).round().clamp(0.0, 255.0) as u8;
    let b = (hue_to_rgb(p, q, h_norm - 1.0 / 3.0) * 255.0).round().clamp(0.0, 255.0) as u8;
    (r, g, b)
}

fn rgb_hex(c: (u8, u8, u8)) -> String {
    format!("#{:02x}{:02x}{:02x}", c.0, c.1, c.2)
}

fn rel_luminance(c: (u8, u8, u8)) -> f64 {
    fn chan(v: u8) -> f64 {
        let x = v as f64 / 255.0;
        if x <= 0.03928 { x / 12.92 } else { ((x + 0.055) / 1.055).powf(2.4) }
    }
    0.2126 * chan(c.0) + 0.7152 * chan(c.1) + 0.0722 * chan(c.2)
}

fn wcag_contrast(a: (u8, u8, u8), b: (u8, u8, u8)) -> f64 {
    let la = rel_luminance(a);
    let lb = rel_luminance(b);
    let (hi, lo) = if la > lb { (la, lb) } else { (lb, la) };
    (hi + 0.05) / (lo + 0.05)
}

fn ensure_contrast(h: f64, s: f64, mut l: f64, bg: (u8, u8, u8), min_ratio: f64, light_mode: bool) -> (u8, u8, u8) {
    let step = if light_mode { -0.025 } else { 0.025 };
    for _ in 0..32 {
        let cand = hsl_to_rgb(h, s, l);
        if wcag_contrast(cand, bg) >= min_ratio {
            return cand;
        }
        l = (l + step).clamp(0.05, 0.96);
    }
    hsl_to_rgb(h, s, l)
}

fn hue_distance(a: f64, b: f64) -> f64 {
    let d = ((a - b).abs()) % 360.0;
    if d > 180.0 { 360.0 - d } else { d }
}

fn hex_bare(hex: &str) -> &str {
    hex.strip_prefix('#').unwrap_or(hex)
}

fn theme_cache_dir() -> PathBuf {
    let base = env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())).join(".cache")
        });
    base.join("quickshell-theme")
}

fn config_home_dir() -> PathBuf {
    env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())).join(".config")
        })
}

fn hypr_send_keyword(cmd: &str) -> bool {
    let Ok(sig) = env::var("HYPRLAND_INSTANCE_SIGNATURE") else { return false };
    if sig.trim().is_empty() {
        return false;
    }
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| format!("/run/user/{}", unsafe { libc::getuid() }));
    let sock = PathBuf::from(rt).join("hypr").join(&sig).join(".socket.sock");
    let Ok(mut stream) = std::os::unix::net::UnixStream::connect(&sock) else {
        return false;
    };
    let _ = stream.set_write_timeout(Some(std::time::Duration::from_millis(500)));
    use std::io::Write;
    stream.write_all(cmd.as_bytes()).is_ok()
}

fn signal_processes_by_comm(target_comm: &str, sig: i32) {
    let Ok(rd) = fs::read_dir("/proc") else { return };
    for entry in rd.flatten() {
        let fname = entry.file_name();
        let Some(s) = fname.to_str() else { continue };
        let Ok(pid) = s.parse::<i32>() else { continue };
        if pid <= 1 {
            continue;
        }
        if let Ok(comm) = fs::read_to_string(entry.path().join("comm")) {
            if comm.trim() == target_comm {
                unsafe {
                    libc::kill(pid, sig);
                }
            }
        }
    }
}

fn ensure_gtk_import(gtk_css: &Path, target_css: &Path) -> bool {
    let import_line = format!("@import url(\"file://{}\");", target_css.display());
    if let Some(parent) = gtk_css.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let existing = fs::read_to_string(gtk_css).unwrap_or_default();
    if existing.contains(&import_line) || existing.contains("quickshell-theme/gtk-colors.css") {
        return true;
    }
    let mut next = String::with_capacity(existing.len() + import_line.len() + 64);
    next.push_str("/* QuickShellUA auto-synced theme colors */\n");
    next.push_str(&import_line);
    next.push('\n');
    if !existing.is_empty() {
        next.push('\n');
        next.push_str(&existing);
    }
    fs::write(gtk_css, next).is_ok()
}

fn sync_system_colors(pal: &PaletteResult) -> Vec<String> {
    let mut synced = Vec::new();
    let cache_dir = theme_cache_dir();
    if fs::create_dir_all(&cache_dir).is_err() {
        return synced;
    }
    let cfg_dir = config_home_dir();

    let bg = &pal.background;
    let surf = &pal.surface;
    let acc = &pal.accent;
    let acc2 = &pal.secondary_accent;
    let txt = &pal.text;
    let sub = &pal.secondary_text;
    let brd = &pal.border;
    let ok = &pal.success;
    let warn = &pal.warning;
    let err = &pal.error;

    // 1. Hyprland colors file + live UNIX-socket border update
    let hypr_conf = format!(
        "# Auto-generated by QuickShellUA (qsua wall palette --sync-system)\n\
         $qsua_bg = rgb({})\n\
         $qsua_surface = rgb({})\n\
         $qsua_accent = rgb({})\n\
         $qsua_accent2 = rgb({})\n\
         $qsua_border = rgb({})\n\
         $qsua_text = rgb({})\n\
         \n\
         general {{\n\
             col.active_border = rgba({}ee) rgba({}ee) 45deg\n\
             col.inactive_border = rgba({}aa)\n\
         }}\n",
        hex_bare(bg), hex_bare(surf), hex_bare(acc), hex_bare(acc2),
        hex_bare(brd), hex_bare(txt),
        hex_bare(acc), hex_bare(acc2), hex_bare(brd)
    );
    let mut hypr_ok = fs::write(cache_dir.join("hyprland-colors.conf"), hypr_conf).is_ok();
    let live_a = hypr_send_keyword(&format!(
        "keyword general:col.active_border rgba({}ee) rgba({}ee) 45deg",
        hex_bare(acc), hex_bare(acc2)
    ));
    let live_i = hypr_send_keyword(&format!(
        "keyword general:col.inactive_border rgba({}aa)",
        hex_bare(brd)
    ));
    hypr_ok = hypr_ok || live_a || live_i;
    if hypr_ok {
        synced.push("hyprland".to_string());
    }

    // 2. Kitty colors + live SIGUSR1 reload
    let kitty_conf = format!(
        "# Auto-generated by QuickShellUA (qsua wall palette --sync-system)\n\
         background {bg}\n\
         foreground {txt}\n\
         cursor {acc}\n\
         cursor_text_color {bg}\n\
         selection_background {acc}\n\
         selection_foreground {bg}\n\
         active_border_color {acc}\n\
         inactive_border_color {brd}\n\
         active_tab_background {acc}\n\
         active_tab_foreground {bg}\n\
         inactive_tab_background {surf}\n\
         inactive_tab_foreground {sub}\n\
         color0 {bg}\n\
         color8 {brd}\n\
         color1 {err}\n\
         color9 {err}\n\
         color2 {ok}\n\
         color10 {ok}\n\
         color3 {warn}\n\
         color11 {warn}\n\
         color4 {acc}\n\
         color12 {acc}\n\
         color5 {acc2}\n\
         color13 {acc2}\n\
         color6 {acc2}\n\
         color14 {acc2}\n\
         color7 {sub}\n\
         color15 {txt}\n"
    );
    if fs::write(cache_dir.join("kitty-colors.conf"), kitty_conf).is_ok() {
        signal_processes_by_comm("kitty", libc::SIGUSR1);
        synced.push("kitty".to_string());
    }

    // 3. Alacritty colors TOML
    let alacritty_toml = format!(
        "# Auto-generated by QuickShellUA (qsua wall palette --sync-system)\n\
         [colors.primary]\n\
         background = \"{bg}\"\n\
         foreground = \"{txt}\"\n\
         \n\
         [colors.cursor]\n\
         text = \"{bg}\"\n\
         cursor = \"{acc}\"\n\
         \n\
         [colors.normal]\n\
         black = \"{bg}\"\n\
         red = \"{err}\"\n\
         green = \"{ok}\"\n\
         yellow = \"{warn}\"\n\
         blue = \"{acc}\"\n\
         magenta = \"{acc2}\"\n\
         cyan = \"{acc2}\"\n\
         white = \"{sub}\"\n\
         \n\
         [colors.bright]\n\
         black = \"{brd}\"\n\
         red = \"{err}\"\n\
         green = \"{ok}\"\n\
         yellow = \"{warn}\"\n\
         blue = \"{acc}\"\n\
         magenta = \"{acc2}\"\n\
         cyan = \"{acc2}\"\n\
         white = \"{txt}\"\n"
    );
    if fs::write(cache_dir.join("alacritty-colors.toml"), alacritty_toml).is_ok() {
        synced.push("alacritty".to_string());
    }

    // 4. GTK3 / GTK4 CSS + non-destructive @import
    let gtk_css_path = cache_dir.join("gtk-colors.css");
    let gtk_css = format!(
        "/* Auto-generated by QuickShellUA (qsua wall palette --sync-system) */\n\
         @define-color accent_bg_color {acc};\n\
         @define-color accent_color {acc};\n\
         @define-color accent_fg_color {bg};\n\
         @define-color window_bg_color {bg};\n\
         @define-color window_fg_color {txt};\n\
         @define-color view_bg_color {surf};\n\
         @define-color view_fg_color {txt};\n\
         @define-color headerbar_bg_color {surf};\n\
         @define-color headerbar_fg_color {txt};\n\
         @define-color headerbar_border_color {brd};\n\
         @define-color card_bg_color {surf};\n\
         @define-color card_fg_color {txt};\n\
         @define-color popover_bg_color {surf};\n\
         @define-color popover_fg_color {txt};\n\
         @define-color success_color {ok};\n\
         @define-color warning_color {warn};\n\
         @define-color error_color {err};\n"
    );
    if fs::write(&gtk_css_path, gtk_css).is_ok() {
        let g3 = ensure_gtk_import(&cfg_dir.join("gtk-3.0/gtk.css"), &gtk_css_path);
        let g4 = ensure_gtk_import(&cfg_dir.join("gtk-4.0/gtk.css"), &gtk_css_path);
        if g3 || g4 {
            synced.push("gtk".to_string());
        }
    }

    // 5. btop drop-in theme
    let btop_dir = cfg_dir.join("btop");
    if btop_dir.exists() {
        let themes_dir = btop_dir.join("themes");
        if fs::create_dir_all(&themes_dir).is_ok() {
            let btop_theme = format!(
                "# Auto-generated by QuickShellUA (qsua wall palette --sync-system)\n\
                 theme[main_bg]=\"{bg}\"\n\
                 theme[main_fg]=\"{txt}\"\n\
                 theme[title]=\"{txt}\"\n\
                 theme[hi_fg]=\"{acc}\"\n\
                 theme[selected_bg]=\"{acc}\"\n\
                 theme[selected_fg]=\"{bg}\"\n\
                 theme[inactive_fg]=\"{sub}\"\n\
                 theme[proc_misc]=\"{acc2}\"\n\
                 theme[cpu_box]=\"{brd}\"\n\
                 theme[mem_box]=\"{brd}\"\n\
                 theme[net_box]=\"{brd}\"\n\
                 theme[proc_box]=\"{brd}\"\n\
                 theme[div_line]=\"{brd}\"\n\
                 theme[temp_start]=\"{ok}\"\n\
                 theme[temp_mid]=\"{warn}\"\n\
                 theme[temp_end]=\"{err}\"\n\
                 theme[cpu_start]=\"{acc}\"\n\
                 theme[cpu_mid]=\"{acc2}\"\n\
                 theme[cpu_end]=\"{err}\"\n\
                 theme[free_start]=\"{ok}\"\n\
                 theme[cached_start]=\"{acc2}\"\n\
                 theme[available_start]=\"{acc}\"\n\
                 theme[used_start]=\"{warn}\"\n\
                 theme[download_start]=\"{acc}\"\n\
                 theme[upload_start]=\"{acc2}\"\n"
            );
            if fs::write(themes_dir.join("quickshell.theme"), btop_theme).is_ok() {
                synced.push("btop".to_string());
            }
        }
    }

    // 6. cava drop-in theme + SIGUSR2 reload
    let cava_dir = cfg_dir.join("cava");
    if cava_dir.exists() {
        let themes_dir = cava_dir.join("themes");
        if fs::create_dir_all(&themes_dir).is_ok() {
            let cava_theme = format!(
                "# Auto-generated by QuickShellUA (qsua wall palette --sync-system)\n\
                 [color]\n\
                 gradient = 1\n\
                 gradient_color_1 = '{acc}'\n\
                 gradient_color_2 = '{acc2}'\n\
                 gradient_color_3 = '{txt}'\n"
            );
            if fs::write(themes_dir.join("quickshell"), cava_theme).is_ok() {
                signal_processes_by_comm("cava", libc::SIGUSR2);
                synced.push("cava".to_string());
            }
        }
    }

    synced
}

fn cmd_palette(args: &[String]) -> i32 {
    let mut path_arg: Option<String> = None;
    let mut mode_arg = "dark".to_string();
    let mut cache_dir = default_cache_dir();
    let mut sync_system = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--mode" => {
                i += 1;
                if i < args.len() {
                    mode_arg = args[i].to_ascii_lowercase();
                }
            }
            "--cache-dir" => {
                i += 1;
                if i < args.len() {
                    cache_dir = expand_tilde(&args[i]);
                }
            }
            "--sync-system" => {
                sync_system = true;
            }
            s if !s.starts_with('-') && path_arg.is_none() => {
                path_arg = Some(s.to_string());
            }
            _ => {}
        }
        i += 1;
    }

    let raw_path = match path_arg {
        Some(p) if !p.trim().is_empty() => p,
        _ => {
            eprintln!("Usage: wall-ctl palette <image_path> [--mode dark|light]");
            return 2;
        }
    };

    let src_path = expand_tilde(&raw_path);
    if !src_path.is_file() {
        return print_apply_err(&format!("file not found: {}", src_path.display()), 44);
    }

    // Fast path: reuse existing 560px cached thumbnail if present so palette extraction stays < 15 ms!
    let mut decode_path = src_path.clone();
    if let (Ok(canon), Ok(meta)) = (fs::canonicalize(&src_path), fs::metadata(&src_path)) {
        let mtime_ns = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let key = format!(
            "{}\0{}\0{}\0{}",
            canon.to_string_lossy(),
            mtime_ns,
            meta.len(),
            DEFAULT_THUMB_WIDTH
        );
        let thumb = cache_dir.join(format!("{:016x}.jpg", fnv1a_64(key.as_bytes())));
        if thumb.is_file() {
            decode_path = thumb;
        }
    }

    let img = match image::open(&decode_path) {
        Ok(im) => im,
        Err(e) => return print_apply_err(&format!("decode failed: {e}"), 1),
    };

    // Downscale to 96x96 using Nearest for sub-10ms quantization
    let small = img.resize_exact(96, 96, FilterType::Nearest).to_rgb8();

    // 36 hue buckets (10 deg each) weighted by saturation & mid-lightness to filter out muddy greys
    let mut buckets = [(0.0f64, 0.0f64, 0.0f64, 0.0f64); 36]; // (weight, r_sum, g_sum, b_sum)
    let mut all_r = 0.0f64;
    let mut all_g = 0.0f64;
    let mut all_b = 0.0f64;
    let mut all_n = 0.0f64;

    for p in small.pixels() {
        let [r, g, b] = p.0;
        all_r += r as f64;
        all_g += g as f64;
        all_b += b as f64;
        all_n += 1.0;

        let (h, s, l) = rgb_to_hsl(r, g, b);
        if s < 0.16 || l < 0.10 || l > 0.90 {
            continue;
        }
        let idx = (((h / 10.0).floor() as usize) % 36).min(35);
        // Favor saturated, mid-luminance hues
        let l_weight = 1.0 - (l - 0.5).abs() * 1.4;
        let w = (s * s) * l_weight.max(0.15);
        buckets[idx].0 += w;
        buckets[idx].1 += r as f64 * w;
        buckets[idx].2 += g as f64 * w;
        buckets[idx].3 += b as f64 * w;
    }

    let mut ranked: Vec<(f64, f64, f64, f64)> = Vec::new(); // (weight, h, s, l)
    for (w, rs, gs, bs) in buckets {
        if w > 0.01 {
            let r = (rs / w).round().clamp(0.0, 255.0) as u8;
            let g = (gs / w).round().clamp(0.0, 255.0) as u8;
            let b = (bs / w).round().clamp(0.0, 255.0) as u8;
            let (h, s, l) = rgb_to_hsl(r, g, b);
            ranked.push((w, h, s, l));
        }
    }
    ranked.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));

    // Dominant accent hue (fallback to cool blue if image is pure greyscale)
    let (primary_h, primary_s) = if let Some(&(_, h, s, _)) = ranked.first() {
        (h, s.clamp(0.48, 0.88))
    } else {
        let avg_r = (all_r / all_n.max(1.0)).round() as u8;
        let avg_g = (all_g / all_n.max(1.0)).round() as u8;
        let avg_b = (all_b / all_n.max(1.0)).round() as u8;
        let (h, s, _) = rgb_to_hsl(avg_r, avg_g, avg_b);
        if s > 0.08 { (h, 0.55) } else { (215.0, 0.65) }
    };

    // Secondary accent: pick strongest distinct hue >= 38 deg away, or analogous +45 deg shift
    let (secondary_h, secondary_s) = ranked
        .iter()
        .skip(1)
        .find(|&&(_, h, _, _)| hue_distance(h, primary_h) >= 38.0)
        .map(|&(_, h, s, _)| (h, s.clamp(0.45, 0.85)))
        .unwrap_or(((primary_h + 45.0) % 360.0, (primary_s * 0.92).clamp(0.42, 0.82)));

    let light_mode = mode_arg == "light";
    let bg_sat = (primary_s * 0.28).clamp(0.08, 0.22);

    let (bg, surf, border, text, text_sub, accent, accent2, success, warning, error) = if light_mode {
        let bg = hsl_to_rgb(primary_h, bg_sat, 0.96);
        let surf = hsl_to_rgb(primary_h, bg_sat * 0.9, 0.90);
        let border = hsl_to_rgb(primary_h, bg_sat * 0.85, 0.78);
        let text = ensure_contrast(primary_h, bg_sat * 0.6, 0.14, bg, 10.0, true);
        let text_sub = ensure_contrast(primary_h, bg_sat * 0.5, 0.35, bg, 4.8, true);
        let accent = ensure_contrast(primary_h, primary_s.clamp(0.55, 0.88), 0.42, bg, 4.6, true);
        let accent2 = ensure_contrast(secondary_h, secondary_s.clamp(0.50, 0.85), 0.44, bg, 4.5, true);
        let success = ensure_contrast(145.0, 0.55, 0.36, bg, 4.5, true);
        let warning = ensure_contrast(36.0, 0.72, 0.38, bg, 4.5, true);
        let error = ensure_contrast(350.0, 0.68, 0.44, bg, 4.5, true);
        (bg, surf, border, text, text_sub, accent, accent2, success, warning, error)
    } else {
        let bg = hsl_to_rgb(primary_h, bg_sat, 0.085);
        let surf = hsl_to_rgb(primary_h, bg_sat * 0.95, 0.155);
        let border = hsl_to_rgb(primary_h, bg_sat * 0.9, 0.28);
        let text = ensure_contrast(primary_h, bg_sat * 0.5, 0.91, bg, 10.0, false);
        let text_sub = ensure_contrast(primary_h, bg_sat * 0.45, 0.70, bg, 5.0, false);
        let accent = ensure_contrast(primary_h, primary_s.clamp(0.55, 0.90), 0.68, surf, 4.6, false);
        let accent2 = ensure_contrast(secondary_h, secondary_s.clamp(0.50, 0.86), 0.72, surf, 4.5, false);
        let success = ensure_contrast(142.0, 0.55, 0.68, surf, 4.5, false);
        let warning = ensure_contrast(40.0, 0.78, 0.72, surf, 4.5, false);
        let error = ensure_contrast(350.0, 0.76, 0.68, surf, 4.5, false);
        (bg, surf, border, text, text_sub, accent, accent2, success, warning, error)
    };

    let mut res = PaletteResult {
        ok: true,
        mode: if light_mode { "light".to_string() } else { "dark".to_string() },
        background: rgb_hex(bg),
        surface: rgb_hex(surf),
        accent: rgb_hex(accent),
        secondary_accent: rgb_hex(accent2),
        text: rgb_hex(text),
        secondary_text: rgb_hex(text_sub),
        border: rgb_hex(border),
        success: rgb_hex(success),
        warning: rgb_hex(warning),
        error: rgb_hex(error),
        synced_targets: Vec::new(),
    };
    if sync_system {
        res.synced_targets = sync_system_colors(&res);
    }
    match serde_json::to_string(&res) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => print_apply_err(&format!("JSON serialization failed: {e}"), 1),
    }
}

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage:\n  qsua wall scan <dir> [--thumb-width 560] [--cache-dir <path>]\n  qsua wall apply --path <file> --monitor <all|NAME> --mode <fill|fit|stretch|center>\n  qsua wall palette <image_path> [--mode dark|light]");
        return 2;
    }
    match args[0].as_str() {
        "scan" => cmd_scan(&args[1..]),
        "apply" => cmd_apply(&args[1..]),
        "palette" => cmd_palette(&args[1..]),
        "-h" | "--help" => {
            println!("wall-ctl — native wallpaper & palette engine for QuickShellUA");
            println!("  wall-ctl scan <dir> [--thumb-width 560] [--cache-dir <path>]");
            println!("  wall-ctl apply --path <file> --monitor <all|NAME> --mode <fill|fit|stretch|center>");
            println!("  wall-ctl palette <image_path> [--mode dark|light]");
            0
        }
        other => {
            eprintln!("Unknown subcommand: {other}");
            2
        }
    }
}
