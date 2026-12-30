pub mod analyze;
pub mod harmony;
mod palette;
pub mod theme;

pub use harmony::{run_luma_cli, run_palette_cli};

use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use image::{GenericImageView, Rgb, RgbImage};
use rayon::prelude::*;
use serde::Serialize;
use std::env;
use std::fs;
use std::io::BufWriter;
use std::path::{Path, PathBuf};
use std::process;
use std::time::UNIX_EPOCH;

const MAX_SCAN_FILES: usize = 2000;
const DEFAULT_THUMB_WIDTH: u32 = 560;
const JPEG_QUALITY: u8 = 82;

#[derive(Clone, Serialize)]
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

pub(crate) fn expand_tilde(raw: &str) -> PathBuf {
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
    if let Ok(qcache) = env::var("QSUA_CACHE_DIR") {
        if !qcache.trim().is_empty() {
            return PathBuf::from(qcache).join("wallpapers");
        }
    }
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

    // Cap rayon thumbnail decoding to 3 threads so scanning 1000+ high-res wallpapers
    // never triggers a 24-thread multi-hundred-MiB memory spike.
    let thumb_pool = rayon::ThreadPoolBuilder::new().num_threads(3).build().ok();
    let build_entries = || -> Vec<WallpaperEntry> {
        candidates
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
                    match generate_thumb_rust(&path, &thumb_path, thumb_width) {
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
            .collect()
    };
    let mut entries: Vec<WallpaperEntry> = match thumb_pool {
        Some(pool) => pool.install(build_entries),
        None => build_entries(),
    };

    entries.sort_by_key(|a| a.name.to_lowercase());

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
    let raw = hypr_ipc::request("j/monitors")
        .map_err(|e| format!("failed to query Hyprland monitors socket: {e}"))?;
    let val: serde_json::Value =
        serde_json::from_str(&raw).map_err(|e| format!("invalid Hyprland monitors JSON: {e}"))?;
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
        match hypr_ipc::request(&format!("hyprpaper wallpaper {spec}")) {
            Ok(resp) if hypr_ipc::is_ok_response(&resp) => applied.push(mon),
            Ok(resp) => {
                return print_apply_err(
                    &format!("hyprpaper socket error: {}", resp.trim()),
                    1,
                );
            }
            Err(e) => return print_apply_err(&format!("failed to contact Hyprland socket: {e}"), 1),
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

pub(crate) fn theme_cache_dir() -> PathBuf {
    if let Ok(qcache) = env::var("QSUA_CACHE_DIR") {
        if !qcache.trim().is_empty() {
            return PathBuf::from(qcache).join("palette");
        }
    }
    let base = env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())).join(".cache")
        });
    base.join("quickshell-theme")
}

pub(crate) fn cached_thumb_for(src_path: &Path) -> Option<PathBuf> {
    let cache_dir = default_cache_dir();
    let (Ok(canon), Ok(meta)) = (fs::canonicalize(src_path), fs::metadata(src_path)) else {
        return None;
    };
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
    if thumb.is_file() { Some(thumb) } else { None }
}

fn cmd_palette(args: &[String]) -> i32 {
    let mut path_arg: Option<String> = None;
    let mut mode_arg = "dark".to_string();
    let mut scheme_arg = "fidelity".to_string();
    let mut seed_arg: Option<String> = None;
    let mut surface_tint: f64 = 0.35;
    let mut vibrancy: f64 = 1.0;
    let mut cache_dir = default_cache_dir();
    let mut sync_system = false;
    let mut sync_targets: Vec<String> = Vec::new();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--mode" => {
                i += 1;
                if i < args.len() {
                    mode_arg = args[i].to_ascii_lowercase();
                }
            }
            "--scheme" => {
                i += 1;
                if i < args.len() {
                    scheme_arg = args[i].to_ascii_lowercase();
                }
            }
            "--seed" => {
                i += 1;
                if i < args.len() && !args[i].trim().is_empty() {
                    seed_arg = Some(args[i].trim().to_string());
                }
            }
            "--surface-tint" => {
                i += 1;
                if i < args.len() {
                    if let Ok(v) = args[i].parse::<f64>() {
                        if v.is_finite() {
                            surface_tint = v.clamp(0.0, 1.0);
                        }
                    }
                }
            }
            "--vibrancy" => {
                i += 1;
                if i < args.len() {
                    if let Ok(v) = args[i].parse::<f64>() {
                        if v.is_finite() {
                            vibrancy = v.clamp(0.5, 1.5);
                        }
                    }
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
            "--sync-targets" => {
                i += 1;
                if i < args.len() {
                    sync_targets = args[i]
                        .split(',')
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .collect();
                }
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
            eprintln!("Usage: qsua wall palette <image_path> [--mode dark|light] [--scheme fidelity|vibrant|tonal|expressive|monochrome] [--seed #RRGGBB] [--surface-tint 0.0..1.0] [--vibrancy 0.5..1.5] [--sync-system]");
            return 2;
        }
    };

    let src_path = expand_tilde(&raw_path);
    if !src_path.is_file() {
        return print_apply_err(&format!("file not found: {}", src_path.display()), 44);
    }

    // Fast path: reuse existing 560px cached thumbnail if present so palette extraction stays <= 20 ms!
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

    // Downscale to 192x192 using Triangle for accurate, fast (<= 30ms) OKLab k-means++ quantization
    let small = img.resize_exact(192, 192, FilterType::Triangle).to_rgb8();

    let opts = palette::PaletteOptions {
        light_mode: mode_arg == "light",
        scheme: palette::PaletteScheme::parse(&scheme_arg),
        seed_rgb: seed_arg.as_deref().and_then(palette::parse_hex_rgb),
        surface_tint,
        vibrancy,
    };

    let mut res = palette::generate_palette(&small, &opts);
    // Always write latest palette.json to ~/.cache/quickshell-theme/ for wave & qsua theme apply
    let cache_dir_theme = theme_cache_dir();
    if let Ok(json_pretty) = serde_json::to_string_pretty(&res) {
        let _ = theme::atomic_write(&cache_dir_theme.join("palette.json"), &json_pretty);
    }
    if sync_system {
        let saved = theme::SavedPalette::from(&res);
        let rep = theme::apply_targets(&saved, &sync_targets);
        res.synced_targets = rep.applied;
        res.osc_ptys = Some(rep.osc_ptys);
    }
    match serde_json::to_string(&res) {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => print_apply_err(&format!("JSON serialization failed: {e}"), 1),
    }
}

pub fn run_theme(args: &[String]) -> i32 {
    theme::run_theme(args)
}

fn cmd_analyze(args: &[String]) -> i32 {
    let mut path_arg: Option<String> = None;
    let mut mon_w: u32 = 1920;
    let mut mon_h: u32 = 1080;
    let mut top_bar: u32 = 48;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--monitor-w" | "--width" => {
                i += 1;
                if i < args.len() {
                    mon_w = args[i].parse().unwrap_or(1920);
                }
            }
            "--monitor-h" | "--height" => {
                i += 1;
                if i < args.len() {
                    mon_h = args[i].parse().unwrap_or(1080);
                }
            }
            "--top-bar" => {
                i += 1;
                if i < args.len() {
                    top_bar = args[i].parse().unwrap_or(48);
                }
            }
            s if !s.starts_with('-') && path_arg.is_none() => {
                path_arg = Some(s.to_string());
            }
            _ => {}
        }
        i += 1;
    }
    let Some(raw) = path_arg else {
        return print_apply_err("usage: qsua wall analyze <image_path> [--monitor-w W] [--monitor-h H] [--top-bar PX]", 2);
    };
    let expanded = expand_tilde(&raw);
    match analyze::analyze_file(&expanded, mon_w, mon_h, top_bar) {
        Ok(res) => {
            println!("{}", serde_json::to_string(&res).unwrap_or_default());
            0
        }
        Err(e) => print_apply_err(&e, 1),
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
        "analyze" => cmd_analyze(&args[1..]),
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

// ============================================================================
// In-process mtime-cached pagination & stats for `wall.page` / `wall.stats` RPC
// ============================================================================

type WallIndexCache = std::sync::Mutex<std::collections::HashMap<String, (u128, Vec<WallpaperEntry>)>>;
static WALL_INDEX_CACHE: std::sync::OnceLock<WallIndexCache> = std::sync::OnceLock::new();

fn dir_mtime_ns(dir: &Path) -> u128 {
    fs::metadata(dir)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0)
}

fn scan_folder_cached(folder: &str, thumb_width: u32) -> Result<Vec<WallpaperEntry>, String> {
    let dir = expand_tilde(folder);
    if !dir.is_dir() {
        return Err(format!("not a directory: {}", dir.display()));
    }
    let key = format!("{}|{thumb_width}", dir.display());
    let mtime = dir_mtime_ns(&dir);
    let cache = WALL_INDEX_CACHE.get_or_init(|| std::sync::Mutex::new(std::collections::HashMap::new()));
    if let Ok(g) = cache.lock() {
        if let Some((cached_mtime, entries)) = g.get(&key) {
            if *cached_mtime == mtime {
                return Ok(entries.clone());
            }
        }
    }

    let cache_dir = default_cache_dir();
    let _ = fs::create_dir_all(&cache_dir);
    let mut candidates: Vec<(PathBuf, String, &'static str, u64, u128)> = Vec::new();
    let rd = fs::read_dir(&dir).map_err(|e| format!("read_dir: {e}"))?;
    for entry in rd.flatten() {
        let p = entry.path();
        if !p.is_file() {
            continue;
        }
        let ext = p
            .extension()
            .and_then(|s| s.to_str())
            .unwrap_or("")
            .to_ascii_lowercase();
        let fmt: &'static str = match ext.as_str() {
            "jpg" | "jpeg" => "jpg",
            "png" => "png",
            "webp" => "webp",
            "bmp" => "bmp",
            "gif" => "gif",
            "avif" => "avif",
            _ => continue,
        };
        let Ok(meta) = entry.metadata() else { continue };
        let size_bytes = meta.len();
        if size_bytes == 0 {
            continue;
        }
        let fmtime = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let name = p
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("")
            .to_string();
        candidates.push((p, name, fmt, size_bytes, fmtime));
    }

    // Lightweight metadata-only scan: NEVER decode full-res images or spawn rayon
    // pools inside the long-lived `qsua daemon` (prevents 64 MiB glibc thread arenas).
    // Missing thumbnails are generated by the short-lived `qsua wall scan` subprocess.
    let mut entries: Vec<WallpaperEntry> = Vec::with_capacity(candidates.len());
    for (path, name, fmt, size_bytes, mtime_ns) in candidates {
        let path_str = path.to_string_lossy().into_owned();
        let hkey = format!("{path_str}\0{mtime_ns}\0{size_bytes}\0{thumb_width}");
        let hash = fnv1a_64(hkey.as_bytes());
        let thumb_path = cache_dir.join(format!("{hash:016x}.jpg"));
        let (width, height) = match imagesize::size(&path) {
            Ok(dim) => (dim.width as u32, dim.height as u32),
            Err(_) => (0, 0),
        };
        let thumb_str = if thumb_path.is_file() {
            thumb_path.to_string_lossy().into_owned()
        } else {
            if width == 0 || height == 0 {
                continue;
            }
            path_str.clone()
        };
        entries.push(WallpaperEntry {
            name,
            path: path_str,
            thumb: thumb_str,
            width,
            height,
            format: fmt.to_string(),
            size_bytes,
        });
    }
    entries.sort_by_key(|a| a.name.to_lowercase());

    if let Ok(mut g) = cache.lock() {
        if g.len() >= 4 && !g.contains_key(&key) {
            g.clear();
        }
        g.insert(key, (mtime, entries.clone()));
    }
    Ok(entries)
}

pub fn page_folder(
    folder: &str,
    query: Option<&str>,
    offset: usize,
    limit: usize,
    sort: Option<&str>,
) -> Result<serde_json::Value, String> {
    let mut all = scan_folder_cached(folder, DEFAULT_THUMB_WIDTH)?;
    let q = query.map(|s| s.trim().to_lowercase()).unwrap_or_default();
    if !q.is_empty() {
        all.retain(|e| e.name.to_lowercase().contains(&q));
    }
    match sort.unwrap_or("name") {
        "size" => all.sort_by_key(|a| std::cmp::Reverse(a.size_bytes)),
        "name_desc" => all.sort_by_key(|a| std::cmp::Reverse(a.name.to_lowercase())),
        _ => {}
    }
    let total = all.len();
    let cap = limit.clamp(1, 200);
    let items: Vec<WallpaperEntry> = all.into_iter().skip(offset).take(cap).collect();
    Ok(serde_json::json!({
        "folder": folder,
        "total": total,
        "offset": offset,
        "limit": cap,
        "items": items,
    }))
}

pub fn stats_folder(folder: &str) -> Result<serde_json::Value, String> {
    let all = scan_folder_cached(folder, DEFAULT_THUMB_WIDTH)?;
    let total_bytes: u64 = all.iter().map(|e| e.size_bytes).sum();
    Ok(serde_json::json!({
        "folder": folder,
        "total": all.len(),
        "totalBytes": total_bytes,
    }))
}

#[cfg(test)]
mod page_tests {
    use super::*;

    #[test]
    fn wall_page_and_stats_paginate_and_filter() {
        let dir = env::temp_dir().join(format!("qsua-wall-page-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let img = RgbImage::from_pixel(32, 24, Rgb([20, 40, 80]));
        for name in ["alpha.jpg", "beta_night.jpg", "gamma_night.jpg"] {
            img.save(dir.join(name)).unwrap();
        }
        let dir_s = dir.to_string_lossy().into_owned();
        let p = page_folder(&dir_s, Some("night"), 0, 1, None).unwrap();
        assert_eq!(p["total"], 2);
        assert_eq!(p["items"].as_array().unwrap().len(), 1);
        assert_eq!(p["items"][0]["name"], "beta_night.jpg");

        let st = stats_folder(&dir_s).unwrap();
        assert_eq!(st["total"], 3);
        let _ = fs::remove_dir_all(&dir);
    }
}
