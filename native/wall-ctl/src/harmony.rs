//! Fast 4-harmony wallpaper palette generator (`qsua palette`) and 5-region WCAG
//! edge luminance analyzer (`qsua wallpaper-luma`) for QuickShellUA.
//!
//! Zero external image crates beyond workspace `image 0.25`; supports static images
//! (reusing cached thumbnails when available for <30 ms latency) and video wallpapers
//! via single-frame `ffmpeg` extraction with RAII temp-file cleanup.

use crate::palette::{
    contrast_ratio, ensure_contrast_oklch, extract_clusters, hue_diff_deg, oklab_to_oklch,
    oklch_to_rgb, pick_on_accent, relative_luminance, rgb_hex, select_distinct_candidates,
    ClusterCandidate, Oklch,
};
use crate::theme;
use image::imageops::FilterType;
use image::RgbImage;
use serde::Serialize;
use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

const VIDEO_EXTS: &[&str] = &["mp4", "webm", "mkv", "mov", "avi", "m4v"];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HarmonyKind {
    Calm,
    Vibrant,
    Monochrome,
    Contrast,
}

impl HarmonyKind {
    pub fn parse(s: &str) -> Option<Self> {
        match s.trim().to_ascii_lowercase().as_str() {
            "calm" | "quiet" | "soft" => Some(Self::Calm),
            "vibrant" | "vivid" | "bright" => Some(Self::Vibrant),
            "monochrome" | "mono" | "neutral" => Some(Self::Monochrome),
            "contrast" | "aaa" | "high" => Some(Self::Contrast),
            _ => None,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Calm => "calm",
            Self::Vibrant => "vibrant",
            Self::Monochrome => "monochrome",
            Self::Contrast => "contrast",
        }
    }

    pub const ALL: [HarmonyKind; 4] = [
        HarmonyKind::Calm,
        HarmonyKind::Vibrant,
        HarmonyKind::Monochrome,
        HarmonyKind::Contrast,
    ];
}

#[derive(Debug, Clone, Serialize)]
pub struct HarmonyPalette {
    pub ok: bool,
    pub harmony: String,
    pub mode: String,
    pub bg: String,
    pub background: String,
    pub surface: String,
    pub card: String,
    pub text: String,
    pub subtext: String,
    #[serde(rename = "secondaryText")]
    pub secondary_text: String,
    pub accent: String,
    #[serde(rename = "accentSoft")]
    pub accent_soft: String,
    #[serde(rename = "secondaryAccent")]
    pub secondary_accent: String,
    #[serde(rename = "onAccent")]
    pub on_accent: String,
    pub border: String,
    pub success: String,
    pub warning: String,
    pub error: String,
    pub gradient1: String,
    pub gradient2: String,
    pub ansi: [String; 16],
    #[serde(rename = "contrastRatio")]
    pub contrast_ratio_primary: f64,
    #[serde(rename = "elapsedMs")]
    pub elapsed_ms: u64,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub synced: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct AllHarmoniesOutput {
    pub ok: bool,
    pub mode: String,
    pub harmonies: BTreeMap<String, HarmonyPalette>,
    #[serde(rename = "elapsedMs")]
    pub elapsed_ms: u64,
}

#[derive(Debug, Clone, Serialize)]
pub struct WallpaperLuma {
    pub ok: bool,
    pub top: f64,
    pub bottom: f64,
    pub left: f64,
    pub right: f64,
    pub dock: f64,
    #[serde(rename = "elapsedMs")]
    pub elapsed_ms: u64,
}

struct TempFileGuard(PathBuf);

impl Drop for TempFileGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn is_video_path(path: &Path) -> bool {
    path.extension()
        .and_then(|s| s.to_str())
        .map(|e| VIDEO_EXTS.contains(&e.to_ascii_lowercase().as_str()))
        .unwrap_or(false)
}

fn extract_video_frame(src: &Path) -> Result<TempFileGuard, String> {
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp = env::temp_dir().join(format!("qsua-frame-{}-{stamp}.png", std::process::id()));
    let guard = TempFileGuard(tmp.clone());

    for seek in ["00:00:01", "00:00:00"] {
        let status = Command::new("ffmpeg")
            .args(["-v", "error", "-y", "-ss", seek, "-i"])
            .arg(src)
            .args(["-vframes", "1", "-q:v", "2"])
            .arg(&tmp)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
        if let Ok(st) = status {
            if st.success() && tmp.is_file() && fs::metadata(&tmp).map(|m| m.len() > 0).unwrap_or(false) {
                return Ok(guard);
            }
        }
    }
    Err(format!(
        "failed to extract frame from video '{}' (ensure ffmpeg is installed)",
        src.display()
    ))
}

fn load_media_image(src: &Path, target_w: u32, target_h: u32) -> Result<RgbImage, String> {
    if !src.is_file() {
        return Err(format!("file not found: {}", src.display()));
    }

    let _video_guard: Option<TempFileGuard>;
    let decode_path: PathBuf;

    if is_video_path(src) {
        let guard = extract_video_frame(src)?;
        decode_path = guard.0.clone();
        _video_guard = Some(guard);
    } else {
        _video_guard = None;
        decode_path = crate::cached_thumb_for(src).unwrap_or_else(|| src.to_path_buf());
    }

    let img = image::open(&decode_path).map_err(|e| format!("decode failed: {e}"))?;
    Ok(img
        .resize_exact(target_w, target_h, FilterType::Triangle)
        .to_rgb8())
}

fn pick_secondary_hue(
    distinct: &[ClusterCandidate],
    primary: Oklch,
    min_gap: f64,
    fallback_shift: f64,
) -> Oklch {
    for cand in distinct {
        if hue_diff_deg(cand.lch.h, primary.h) >= min_gap && cand.lch.c >= 0.032 {
            return cand.lch;
        }
    }
    Oklch {
        l: primary.l,
        c: primary.c * 0.88,
        h: (primary.h + fallback_shift + 360.0) % 360.0,
    }
}

struct AnsiParams {
    bg: (u8, u8, u8),
    surface: (u8, u8, u8),
    text: (u8, u8, u8),
    subtext: (u8, u8, u8),
    border: (u8, u8, u8),
    accent_h: f64,
    chroma_scale: f64,
    light_mode: bool,
    min_contrast: f64,
}

fn build_ansi_16(p: &AnsiParams) -> [String; 16] {
    let go_darker = p.light_mode;
    let base_l = if p.light_mode { 0.48 } else { 0.72 };
    let bright_l = if p.light_mode { 0.40 } else { 0.82 };
    let base_c = (0.145 * p.chroma_scale).clamp(0.015, 0.22);
    let bright_c = (0.175 * p.chroma_scale).clamp(0.020, 0.25);

    // Subtle hue harmonization toward wallpaper accent without breaking semantic meaning
    let nudge = |target_h: f64, pull: f64| -> f64 {
        let mut diff = (p.accent_h - target_h) % 360.0;
        if diff > 180.0 {
            diff -= 360.0;
        } else if diff < -180.0 {
            diff += 360.0;
        }
        (target_h + diff.clamp(-18.0, 18.0) * pull + 360.0) % 360.0
    };

    let bg = p.bg;
    let min_contrast = p.min_contrast;
    let c_red = ensure_contrast_oklch(Oklch { l: base_l, c: base_c, h: nudge(22.0, 0.12) }, bg, bg, min_contrast, go_darker);
    let c_green = ensure_contrast_oklch(Oklch { l: base_l + 0.03, c: base_c, h: nudge(146.0, 0.12) }, bg, bg, min_contrast, go_darker);
    let c_yellow = ensure_contrast_oklch(Oklch { l: base_l + 0.06, c: base_c, h: nudge(86.0, 0.12) }, bg, bg, min_contrast, go_darker);
    let c_blue = ensure_contrast_oklch(Oklch { l: base_l, c: base_c, h: nudge(252.0, 0.25) }, bg, bg, min_contrast, go_darker);
    let c_magenta = ensure_contrast_oklch(Oklch { l: base_l, c: base_c, h: nudge(322.0, 0.22) }, bg, bg, min_contrast, go_darker);
    let c_cyan = ensure_contrast_oklch(Oklch { l: base_l + 0.02, c: base_c, h: nudge(198.0, 0.20) }, bg, bg, min_contrast, go_darker);

    let b_red = ensure_contrast_oklch(Oklch { l: bright_l, c: bright_c, h: nudge(24.0, 0.12) }, bg, bg, min_contrast, go_darker);
    let b_green = ensure_contrast_oklch(Oklch { l: bright_l + 0.02, c: bright_c, h: nudge(148.0, 0.12) }, bg, bg, min_contrast, go_darker);
    let b_yellow = ensure_contrast_oklch(Oklch { l: bright_l + 0.04, c: bright_c, h: nudge(88.0, 0.12) }, bg, bg, min_contrast, go_darker);
    let b_blue = ensure_contrast_oklch(Oklch { l: bright_l, c: bright_c, h: nudge(250.0, 0.25) }, bg, bg, min_contrast, go_darker);
    let b_magenta = ensure_contrast_oklch(Oklch { l: bright_l, c: bright_c, h: nudge(320.0, 0.22) }, bg, bg, min_contrast, go_darker);
    let b_cyan = ensure_contrast_oklch(Oklch { l: bright_l + 0.02, c: bright_c, h: nudge(196.0, 0.20) }, bg, bg, min_contrast, go_darker);

    [
        rgb_hex(p.surface),
        rgb_hex(c_red),
        rgb_hex(c_green),
        rgb_hex(c_yellow),
        rgb_hex(c_blue),
        rgb_hex(c_magenta),
        rgb_hex(c_cyan),
        rgb_hex(p.subtext),
        rgb_hex(p.border),
        rgb_hex(b_red),
        rgb_hex(b_green),
        rgb_hex(b_yellow),
        rgb_hex(b_blue),
        rgb_hex(b_magenta),
        rgb_hex(b_cyan),
        rgb_hex(p.text),
    ]
}

fn generate_harmony_from_clusters(
    dom_lch: Oklch,
    distinct: &[ClusterCandidate],
    harmony: HarmonyKind,
    light_mode: bool,
    elapsed_ms: u64,
) -> HarmonyPalette {
    let primary_lch = if let Some(first) = distinct.first() {
        first.lch
    } else {
        Oklch {
            l: 0.65,
            c: 0.14,
            h: if dom_lch.c > 0.015 { dom_lch.h } else { 240.0 },
        }
    };

    let bg_hue = if dom_lch.c > 0.015 { dom_lch.h } else { primary_lch.h };

    let (surf_c, accent_c, sec_c, sec_hue, ansi_chroma, text_min, sub_min, acc_min): (f64, f64, f64, f64, f64, f64, f64, f64) = match harmony {
        HarmonyKind::Calm => {
            let sec = pick_secondary_hue(distinct, primary_lch, 26.0, 32.0);
            let sc = 0.014;
            let ac = (primary_lch.c.clamp(0.08, 0.18) * 0.78).clamp(0.065, 0.135);
            let sc2 = (sec.c.clamp(0.07, 0.16) * 0.75).clamp(0.055, 0.125);
            (sc, ac, sc2, sec.h, 0.82, 8.2, 4.8, 4.6)
        }
        HarmonyKind::Vibrant => {
            let sec = pick_secondary_hue(distinct, primary_lch, 42.0, 58.0);
            let sc = 0.028;
            let ac = (primary_lch.c.clamp(0.12, 0.23) * 1.32).clamp(0.145, 0.27);
            let sc2 = (sec.c.clamp(0.10, 0.21) * 1.25).clamp(0.12, 0.25);
            (sc, ac, sc2, sec.h, 1.22, 8.2, 4.8, 4.6)
        }
        HarmonyKind::Monochrome => {
            let sc = 0.006;
            let ac = 0.018;
            let sc2 = 0.012;
            (sc, ac, sc2, (primary_lch.h + 180.0) % 360.0, 0.18, 8.8, 5.0, 4.8)
        }
        HarmonyKind::Contrast => {
            let sec = pick_secondary_hue(distinct, primary_lch, 45.0, 75.0);
            let sc = 0.008;
            let ac = primary_lch.c.clamp(0.12, 0.21);
            let sc2 = sec.c.clamp(0.10, 0.18);
            (sc, ac, sc2, sec.h, 1.05, 11.5, 6.2, 6.0)
        }
    };

    let (bg, surf, card, border, text, subtext, accent, accent_soft, success, warning, error, grad1, grad2) =
        if light_mode {
            let (bg_l, surf_l, card_l, border_l) = match harmony {
                HarmonyKind::Contrast => (0.992, 0.945, 0.905, 0.62),
                HarmonyKind::Calm => (0.968, 0.932, 0.896, 0.78),
                _ => (0.972, 0.930, 0.888, 0.76),
            };
            let bg = oklch_to_rgb(Oklch { l: bg_l, c: surf_c * 0.45, h: bg_hue });
            let surf = oklch_to_rgb(Oklch { l: surf_l, c: surf_c * 0.65, h: bg_hue });
            let card = oklch_to_rgb(Oklch { l: card_l, c: surf_c * 0.80, h: bg_hue });
            let border = oklch_to_rgb(Oklch { l: border_l, c: surf_c * 0.90, h: bg_hue });

            let text = ensure_contrast_oklch(Oklch { l: 0.16, c: surf_c * 0.30, h: bg_hue }, bg, card, text_min, true);
            let subtext = ensure_contrast_oklch(Oklch { l: 0.38, c: surf_c * 0.45, h: bg_hue }, bg, card, sub_min, true);
            let accent = ensure_contrast_oklch(Oklch { l: 0.50, c: accent_c, h: primary_lch.h }, bg, surf, acc_min, true);
            let accent_soft = ensure_contrast_oklch(Oklch { l: 0.54, c: sec_c, h: sec_hue }, bg, surf, 4.5, true);

            let success = ensure_contrast_oklch(Oklch { l: 0.50, c: 0.14 * ansi_chroma.clamp(0.4, 1.15), h: 148.0 }, bg, surf, 4.5, true);
            let warning = ensure_contrast_oklch(Oklch { l: 0.54, c: 0.14 * ansi_chroma.clamp(0.4, 1.15), h: 76.0 }, bg, surf, 4.5, true);
            let error = ensure_contrast_oklch(Oklch { l: 0.50, c: 0.17 * ansi_chroma.clamp(0.4, 1.15), h: 22.0 }, bg, surf, 4.5, true);
            let grad1 = oklch_to_rgb(Oklch { l: bg_l, c: surf_c * 0.75, h: primary_lch.h });
            let grad2 = oklch_to_rgb(Oklch { l: surf_l, c: surf_c * 1.05, h: sec_hue });
            (bg, surf, card, border, text, subtext, accent, accent_soft, success, warning, error, grad1, grad2)
        } else {
            let (bg_l, surf_l, card_l, border_l) = match harmony {
                HarmonyKind::Contrast => (0.105, 0.175, 0.225, 0.46),
                HarmonyKind::Calm => (0.158, 0.218, 0.268, 0.36),
                HarmonyKind::Vibrant => (0.135, 0.198, 0.258, 0.38),
                HarmonyKind::Monochrome => (0.142, 0.205, 0.262, 0.38),
            };
            let bg = oklch_to_rgb(Oklch { l: bg_l, c: surf_c * 0.85, h: bg_hue });
            let surf = oklch_to_rgb(Oklch { l: surf_l, c: surf_c, h: bg_hue });
            let card = oklch_to_rgb(Oklch { l: card_l, c: surf_c * 1.10, h: bg_hue });
            let border = oklch_to_rgb(Oklch { l: border_l, c: surf_c * 1.15, h: bg_hue });

            let text = ensure_contrast_oklch(Oklch { l: 0.945, c: surf_c * 0.28, h: bg_hue }, bg, card, text_min, false);
            let subtext = ensure_contrast_oklch(Oklch { l: 0.76, c: surf_c * 0.48, h: bg_hue }, bg, card, sub_min, false);
            let accent = ensure_contrast_oklch(Oklch { l: 0.75, c: accent_c, h: primary_lch.h }, bg, surf, acc_min, false);
            let accent_soft = ensure_contrast_oklch(Oklch { l: 0.74, c: sec_c, h: sec_hue }, bg, surf, 4.5, false);

            let success = ensure_contrast_oklch(Oklch { l: 0.77, c: 0.14 * ansi_chroma.clamp(0.4, 1.15), h: 148.0 }, bg, surf, 4.5, false);
            let warning = ensure_contrast_oklch(Oklch { l: 0.82, c: 0.14 * ansi_chroma.clamp(0.4, 1.15), h: 82.0 }, bg, surf, 4.5, false);
            let error = ensure_contrast_oklch(Oklch { l: 0.72, c: 0.17 * ansi_chroma.clamp(0.4, 1.15), h: 20.0 }, bg, surf, 4.5, false);
            let grad1 = oklch_to_rgb(Oklch { l: bg_l, c: surf_c * 1.15, h: primary_lch.h });
            let grad2 = oklch_to_rgb(Oklch { l: surf_l + 0.02, c: surf_c * 1.35, h: sec_hue });
            (bg, surf, card, border, text, subtext, accent, accent_soft, success, warning, error, grad1, grad2)
        };

    let on_accent = pick_on_accent(accent, primary_lch.h);
    let ansi = build_ansi_16(&AnsiParams {
        bg,
        surface: surf,
        text,
        subtext,
        border,
        accent_h: primary_lch.h,
        chroma_scale: ansi_chroma,
        light_mode,
        min_contrast: if harmony == HarmonyKind::Contrast { 5.2 } else { 4.2 },
    });
    let cr = (contrast_ratio(text, card).min(contrast_ratio(text, bg)) * 100.0).round() / 100.0;
    let bg_hex = rgb_hex(bg);
    let sub_hex = rgb_hex(subtext);
    let soft_hex = rgb_hex(accent_soft);

    HarmonyPalette {
        ok: true,
        harmony: harmony.as_str().to_string(),
        mode: if light_mode { "light".to_string() } else { "dark".to_string() },
        bg: bg_hex.clone(),
        background: bg_hex,
        surface: rgb_hex(surf),
        card: rgb_hex(card),
        text: rgb_hex(text),
        subtext: sub_hex.clone(),
        secondary_text: sub_hex,
        accent: rgb_hex(accent),
        accent_soft: soft_hex.clone(),
        secondary_accent: soft_hex,
        on_accent: rgb_hex(on_accent),
        border: rgb_hex(border),
        success: rgb_hex(success),
        warning: rgb_hex(warning),
        error: rgb_hex(error),
        gradient1: rgb_hex(grad1),
        gradient2: rgb_hex(grad2),
        ansi,
        contrast_ratio_primary: cr,
        elapsed_ms,
        synced: Vec::new(),
    }
}

pub fn generate_harmony_palette(
    img: &RgbImage,
    harmony: HarmonyKind,
    light_mode: bool,
) -> HarmonyPalette {
    let t0 = Instant::now();
    let (dom_lab, scored) = extract_clusters(img);
    let dom_lch = oklab_to_oklch(dom_lab);
    let distinct = select_distinct_candidates(&scored, 8);
    generate_harmony_from_clusters(dom_lch, &distinct, harmony, light_mode, t0.elapsed().as_millis() as u64)
}

pub fn generate_all_harmonies(img: &RgbImage, light_mode: bool) -> AllHarmoniesOutput {
    let t0 = Instant::now();
    let (dom_lab, scored) = extract_clusters(img);
    let dom_lch = oklab_to_oklch(dom_lab);
    let distinct = select_distinct_candidates(&scored, 8);
    let elapsed = t0.elapsed().as_millis() as u64;

    let mut map = BTreeMap::new();
    for h in HarmonyKind::ALL {
        let pal = generate_harmony_from_clusters(dom_lch, &distinct, h, light_mode, elapsed);
        map.insert(h.as_str().to_string(), pal);
    }

    AllHarmoniesOutput {
        ok: true,
        mode: if light_mode { "light".to_string() } else { "dark".to_string() },
        harmonies: map,
        elapsed_ms: t0.elapsed().as_millis() as u64,
    }
}

/// Single-pass WCAG 2.1 relative luminance analyzer across 5 edge regions:
///   - `top`:    top 6% of height, full width
///   - `bottom`: bottom 6% of height, full width
///   - `left`:   left 4% of width, full height
///   - `right`:  right 4% of width, full height
///   - `dock`:   bottom 8% of height, center 50% of width (25%..75%)
pub fn compute_wallpaper_luma(img: &RgbImage) -> WallpaperLuma {
    let t0 = Instant::now();
    let w = img.width() as usize;
    let h = img.height() as usize;
    if w == 0 || h == 0 {
        return WallpaperLuma {
            ok: false,
            top: 0.2,
            bottom: 0.2,
            left: 0.2,
            right: 0.2,
            dock: 0.2,
            elapsed_ms: t0.elapsed().as_millis() as u64,
        };
    }

    let top_end = ((h as f64 * 0.06).ceil() as usize).clamp(1, h);
    let bottom_start = h.saturating_sub(((h as f64 * 0.06).ceil() as usize).clamp(1, h));
    let left_end = ((w as f64 * 0.04).ceil() as usize).clamp(1, w);
    let right_start = w.saturating_sub(((w as f64 * 0.04).ceil() as usize).clamp(1, w));
    let dock_y_start = h.saturating_sub(((h as f64 * 0.08).ceil() as usize).clamp(1, h));
    let dock_x_start = w / 4;
    let dock_x_end = ((w * 3) / 4).max(dock_x_start + 1).min(w);

    let (mut top_s, mut top_n) = (0.0f64, 0usize);
    let (mut bot_s, mut bot_n) = (0.0f64, 0usize);
    let (mut left_s, mut left_n) = (0.0f64, 0usize);
    let (mut right_s, mut right_n) = (0.0f64, 0usize);
    let (mut dock_s, mut dock_n) = (0.0f64, 0usize);

    let raw = img.as_raw();
    for y in 0..h {
        let in_top = y < top_end;
        let in_bot = y >= bottom_start;
        let in_dock_y = y >= dock_y_start;
        let row_off = y * w * 3;
        for x in 0..w {
            let in_left = x < left_end;
            let in_right = x >= right_start;
            let in_dock = in_dock_y && x >= dock_x_start && x < dock_x_end;
            if !(in_top || in_bot || in_left || in_right || in_dock) {
                continue;
            }
            let idx = row_off + x * 3;
            let lum = relative_luminance((raw[idx], raw[idx + 1], raw[idx + 2]));
            if in_top {
                top_s += lum;
                top_n += 1;
            }
            if in_bot {
                bot_s += lum;
                bot_n += 1;
            }
            if in_left {
                left_s += lum;
                left_n += 1;
            }
            if in_right {
                right_s += lum;
                right_n += 1;
            }
            if in_dock {
                dock_s += lum;
                dock_n += 1;
            }
        }
    }

    let avg = |sum: f64, n: usize| -> f64 {
        if n == 0 {
            0.2
        } else {
            ((sum / n as f64).clamp(0.0, 1.0) * 10000.0).round() / 10000.0
        }
    };

    WallpaperLuma {
        ok: true,
        top: avg(top_s, top_n),
        bottom: avg(bot_s, bot_n),
        left: avg(left_s, left_n),
        right: avg(right_s, right_n),
        dock: avg(dock_s, dock_n),
        elapsed_ms: t0.elapsed().as_millis() as u64,
    }
}

fn xdg_config_home() -> PathBuf {
    if let Ok(xdg) = env::var("XDG_CONFIG_HOME") {
        if !xdg.trim().is_empty() {
            return PathBuf::from(xdg);
        }
    }
    if let Ok(home) = env::var("HOME") {
        return PathBuf::from(home).join(".config");
    }
    PathBuf::from("/tmp")
}

/// Atomically writes `~/.config/kitty/quickshellua-palette.conf` (never touches `kitty.conf`)
/// and softly signals running Kitty instances if a remote-control socket is present.
pub fn sync_kitty_palette(pal: &HarmonyPalette) -> Result<PathBuf, String> {
    let kitty_dir = xdg_config_home().join("kitty");
    fs::create_dir_all(&kitty_dir).map_err(|e| format!("mkdir kitty: {e}"))?;
    let out_path = kitty_dir.join("quickshellua-palette.conf");

    let mut conf = format!(
        "# Generated by QuickShellUA (`qsua palette --harmony {}`)\n\
         # Add `include quickshellua-palette.conf` to ~/.config/kitty/kitty.conf\n\
         background            {}\n\
         foreground            {}\n\
         cursor                {}\n\
         cursor_text_color     {}\n\
         selection_background  {}\n\
         selection_foreground  {}\n\
         active_border_color   {}\n\
         inactive_border_color {}\n\
         url_color             {}\n\n",
        pal.harmony,
        pal.bg,
        pal.text,
        pal.accent,
        pal.on_accent,
        pal.accent,
        pal.on_accent,
        pal.accent,
        pal.border,
        pal.accent_soft
    );
    for (idx, hex) in pal.ansi.iter().enumerate() {
        conf.push_str(&format!("color{idx:<2} {hex}\n"));
    }

    theme::atomic_write(&out_path, &conf)?;

    // Soft live reload only when a Kitty control socket is available (never blocks or fails)
    let mut sockets: Vec<String> = Vec::new();
    if let Ok(listen) = env::var("KITTY_LISTEN_ON") {
        if !listen.trim().is_empty() {
            sockets.push(listen);
        }
    }
    for base in [PathBuf::from("/tmp"), env::var("XDG_RUNTIME_DIR").map(PathBuf::from).unwrap_or_default()] {
        if !base.is_dir() {
            continue;
        }
        if let Ok(rd) = fs::read_dir(&base) {
            for ent in rd.flatten() {
                let name = ent.file_name();
                let s = name.to_string_lossy();
                if s.starts_with("kitty") {
                    let uri = format!("unix:{}", ent.path().display());
                    if !sockets.contains(&uri) {
                        sockets.push(uri);
                    }
                }
            }
        }
    }
    for sock in sockets.iter().take(4) {
        let _ = Command::new("kitty")
            .args(["@", "--to", sock, "set-colors", "-a", "-c"])
            .arg(&out_path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }

    Ok(out_path)
}

/// Atomically writes `~/.config/gtk-3.0/quickshellua-colors.css` and
/// `~/.config/gtk-4.0/quickshellua-colors.css` (never touches user's `gtk.css`).
pub fn sync_gtk_palette(pal: &HarmonyPalette) -> Result<Vec<PathBuf>, String> {
    let css = format!(
        "/* Generated by QuickShellUA (`qsua palette --harmony {}`) */\n\
         /* Add `@import url(\"quickshellua-colors.css\");` to gtk.css */\n\
         @define-color accent_bg_color {};\n\
         @define-color accent_fg_color {};\n\
         @define-color accent_color {};\n\
         @define-color window_bg_color {};\n\
         @define-color window_fg_color {};\n\
         @define-color view_bg_color {};\n\
         @define-color view_fg_color {};\n\
         @define-color headerbar_bg_color {};\n\
         @define-color headerbar_fg_color {};\n\
         @define-color card_bg_color {};\n\
         @define-color card_fg_color {};\n\
         @define-color popover_bg_color {};\n\
         @define-color popover_fg_color {};\n\
         @define-color dialog_bg_color {};\n\
         @define-color dialog_fg_color {};\n\
         @define-color success_color {};\n\
         @define-color warning_color {};\n\
         @define-color error_color {};\n\
         @define-color borders {};\n",
        pal.harmony,
        pal.accent,
        pal.on_accent,
        pal.accent,
        pal.bg,
        pal.text,
        pal.bg,
        pal.text,
        pal.surface,
        pal.text,
        pal.card,
        pal.text,
        pal.surface,
        pal.text,
        pal.surface,
        pal.text,
        pal.success,
        pal.warning,
        pal.error,
        pal.border,
    );

    let cfg = xdg_config_home();
    let mut written = Vec::with_capacity(2);
    for dir_name in ["gtk-3.0", "gtk-4.0"] {
        let dir = cfg.join(dir_name);
        fs::create_dir_all(&dir).map_err(|e| format!("mkdir {dir_name}: {e}"))?;
        let path = dir.join("quickshellua-colors.css");
        theme::atomic_write(&path, &css)?;
        written.push(path);
    }
    Ok(written)
}

pub fn run_palette_cli(args: &[String]) -> i32 {
    let mut path_arg: Option<String> = None;
    let mut harmony_arg = "calm".to_string();
    let mut mode_arg = "dark".to_string();
    let mut sync_kitty = false;
    let mut sync_gtk = false;
    let mut write_cache = false;
    let mut json_mode = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--harmony" | "-H" => {
                i += 1;
                if i < args.len() {
                    harmony_arg = args[i].to_ascii_lowercase();
                }
            }
            "--mode" | "-m" => {
                i += 1;
                if i < args.len() {
                    mode_arg = args[i].to_ascii_lowercase();
                }
            }
            "--sync-kitty" => sync_kitty = true,
            "--sync-gtk" => sync_gtk = true,
            "--save-cache" => write_cache = true,
            "--json" => json_mode = true,
            "-h" | "--help" => {
                println!("Usage: qsua palette <image_or_video_path> [--harmony calm|vibrant|monochrome|contrast|all] [--mode dark|light] [--sync-kitty] [--sync-gtk] [--save-cache] [--json]");
                return 0;
            }
            s if !s.starts_with('-') && path_arg.is_none() => {
                path_arg = Some(s.to_string());
            }
            _ => {}
        }
        i += 1;
    }

    let Some(raw) = path_arg else {
        eprintln!("Usage: qsua palette <image_or_video_path> [--harmony calm|vibrant|monochrome|contrast|all] [--mode dark|light] [--sync-kitty] [--sync-gtk] [--json]");
        return 2;
    };

    let src = crate::expand_tilde(&raw);
    let img = match load_media_image(&src, 128, 128) {
        Ok(im) => im,
        Err(e) => {
            println!("{}", serde_json::json!({ "ok": false, "error": e }));
            return 1;
        }
    };

    let light_mode = mode_arg == "light";

    if harmony_arg == "all" {
        let all = generate_all_harmonies(&img, light_mode);
        let out = if json_mode {
            serde_json::to_string(&all)
        } else {
            serde_json::to_string_pretty(&all)
        };
        match out {
            Ok(j) => {
                println!("{j}");
                0
            }
            Err(e) => {
                eprintln!("qsua palette: json error: {e}");
                1
            }
        }
    } else {
        let Some(kind) = HarmonyKind::parse(&harmony_arg) else {
            println!("{}", serde_json::json!({
                "ok": false,
                "error": format!("unknown harmony '{harmony_arg}' (expected calm|vibrant|monochrome|contrast|all)")
            }));
            return 2;
        };
        let mut pal = generate_harmony_palette(&img, kind, light_mode);

        if write_cache || sync_kitty || sync_gtk {
            let cache_dir = crate::theme_cache_dir();
            if let Ok(pretty) = serde_json::to_string_pretty(&pal) {
                let _ = theme::atomic_write(&cache_dir.join("palette.json"), &pretty);
            }
        }
        if sync_kitty && sync_kitty_palette(&pal).is_ok() {
            pal.synced.push("kitty".to_string());
        }
        if sync_gtk && sync_gtk_palette(&pal).is_ok() {
            pal.synced.push("gtk".to_string());
        }

        let out = if json_mode {
            serde_json::to_string(&pal)
        } else {
            serde_json::to_string_pretty(&pal)
        };
        match out {
            Ok(j) => {
                println!("{j}");
                0
            }
            Err(e) => {
                eprintln!("qsua palette: json error: {e}");
                1
            }
        }
    }
}

pub fn run_luma_cli(args: &[String]) -> i32 {
    let mut path_arg: Option<String> = None;
    let mut json_mode = false;

    for a in args {
        match a.as_str() {
            "--json" => json_mode = true,
            "-h" | "--help" => {
                println!("Usage: qsua wallpaper-luma <image_or_video_path> [--json]");
                return 0;
            }
            s if !s.starts_with('-') && path_arg.is_none() => {
                path_arg = Some(s.to_string());
            }
            _ => {}
        }
    }

    let Some(raw) = path_arg else {
        eprintln!("Usage: qsua wallpaper-luma <image_or_video_path> [--json]");
        return 2;
    };

    let src = crate::expand_tilde(&raw);
    let img = match load_media_image(&src, 160, 100) {
        Ok(im) => im,
        Err(e) => {
            println!("{}", serde_json::json!({ "ok": false, "error": e }));
            return 1;
        }
    };

    let luma = compute_wallpaper_luma(&img);
    let out = if json_mode {
        serde_json::to_string(&luma)
    } else {
        serde_json::to_string_pretty(&luma)
    };
    match out {
        Ok(j) => {
            println!("{j}");
            0
        }
        Err(e) => {
            eprintln!("qsua wallpaper-luma: json error: {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::palette::{self, rgb_to_oklab};
    use image::Rgb;

    fn sample_wallpaper() -> RgbImage {
        let mut img = RgbImage::from_pixel(128, 128, Rgb([20, 28, 44]));
        for y in 30..85 {
            for x in 30..85 {
                img.put_pixel(x, y, Rgb([45, 165, 240]));
            }
        }
        for y in 85..110 {
            for x in 70..115 {
                img.put_pixel(x, y, Rgb([235, 120, 90]));
            }
        }
        img
    }

    #[test]
    fn harmonies_all_four_valid_and_distinct() {
        let img = sample_wallpaper();
        for light in [false, true] {
            let all = generate_all_harmonies(&img, light);
            assert!(all.ok);
            assert_eq!(all.harmonies.len(), 4);

            for kind in HarmonyKind::ALL {
                let p = all.harmonies.get(kind.as_str()).expect("missing harmony");
                assert!(p.ok);
                assert_eq!(p.ansi.len(), 16);
                for hex in p.ansi.iter().chain([&p.bg, &p.surface, &p.card, &p.text, &p.subtext, &p.accent, &p.accent_soft, &p.border]) {
                    assert!(palette::parse_hex_rgb(hex).is_some(), "invalid hex {hex}");
                }
            }

            let calm_acc = palette::parse_hex_rgb(&all.harmonies["calm"].accent).unwrap();
            let vib_acc = palette::parse_hex_rgb(&all.harmonies["vibrant"].accent).unwrap();
            let mono_acc = palette::parse_hex_rgb(&all.harmonies["monochrome"].accent).unwrap();

            let calm_c = oklab_to_oklch(rgb_to_oklab(calm_acc.0, calm_acc.1, calm_acc.2)).c;
            let vib_c = oklab_to_oklch(rgb_to_oklab(vib_acc.0, vib_acc.1, vib_acc.2)).c;
            let mono_c = oklab_to_oklch(rgb_to_oklab(mono_acc.0, mono_acc.1, mono_acc.2)).c;

            assert!(vib_c > calm_c, "vibrant chroma ({vib_c:.3}) should exceed calm ({calm_c:.3})");
            assert!(mono_c < 0.04, "monochrome chroma ({mono_c:.3}) should stay neutral");
        }
    }

    #[test]
    fn contrast_harmony_meets_wcag_aaa() {
        let imgs = [
            sample_wallpaper(),
            RgbImage::from_pixel(128, 128, Rgb([245, 245, 245])),
            RgbImage::from_pixel(128, 128, Rgb([10, 10, 12])),
            RgbImage::from_pixel(128, 128, Rgb([250, 210, 40])),
        ];
        for img in &imgs {
            for light in [false, true] {
                let p = generate_harmony_palette(img, HarmonyKind::Contrast, light);
                let bg = palette::parse_hex_rgb(&p.bg).unwrap();
                let surf = palette::parse_hex_rgb(&p.surface).unwrap();
                let card = palette::parse_hex_rgb(&p.card).unwrap();
                let txt = palette::parse_hex_rgb(&p.text).unwrap();
                let sub = palette::parse_hex_rgb(&p.subtext).unwrap();
                let acc = palette::parse_hex_rgb(&p.accent).unwrap();

                assert!(contrast_ratio(txt, bg) >= 7.0, "text/bg AAA failed (light={light})");
                assert!(contrast_ratio(txt, surf) >= 7.0, "text/surf AAA failed (light={light})");
                assert!(contrast_ratio(txt, card) >= 7.0, "text/card AAA failed (light={light})");
                assert!(contrast_ratio(sub, bg) >= 4.5, "subtext/bg AA failed (light={light})");
                assert!(contrast_ratio(acc, surf) >= 4.5, "accent/surf AA failed (light={light})");
                assert!(p.contrast_ratio_primary >= 7.0);
            }
        }
    }

    #[test]
    fn wallpaper_luma_five_regions_accuracy() {
        // Synthetic 200x100 image:
        // - Top 10 rows: pure white (luma ~ 1.0)
        // - Bottom 10 rows: dark except center 50% (x in 50..150) which is pure white
        // - Left 8 cols (y in 10..90): mid-bright gray (200,200,200) -> luma ~ 0.58
        // - Right 8 cols (y in 10..90): pure black (luma ~ 0.0)
        let mut img = RgbImage::from_pixel(200, 100, Rgb([15, 15, 15]));
        for y in 0..10 {
            for x in 0..200 {
                img.put_pixel(x, y, Rgb([255, 255, 255]));
            }
        }
        for y in 10..90 {
            for x in 0..8 {
                img.put_pixel(x, y, Rgb([220, 220, 220]));
            }
            for x in 192..200 {
                img.put_pixel(x, y, Rgb([0, 0, 0]));
            }
        }
        for y in 90..100 {
            for x in 50..150 {
                img.put_pixel(x, y, Rgb([255, 255, 255]));
            }
        }

        let luma = compute_wallpaper_luma(&img);
        assert!(luma.ok);
        assert!(luma.top > 0.95, "top should be bright white, got {}", luma.top);
        assert!(luma.dock > 0.95, "dock center-bottom should be bright white, got {}", luma.dock);
        assert!(luma.bottom > 0.45 && luma.bottom < 0.60, "bottom half-white/half-dark expected ~0.5, got {}", luma.bottom);
        assert!(luma.left > 0.55, "left should be bright gray, got {}", luma.left);
        assert!(luma.right < 0.15, "right should be mostly dark, got {}", luma.right);
    }
}
