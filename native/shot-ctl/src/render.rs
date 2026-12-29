use crate::capture::{unique_runtime_png, write_fast_png, MonitorInfo};
use crate::color::parse_hex_color;
use image::codecs::png::{CompressionType, FilterType, PngEncoder};
use image::{ColorType, ImageEncoder};
use serde::{Deserialize, Serialize};
use std::env;
use std::fs::{self, File};
use std::io::BufWriter;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Copy, Deserialize)]
pub struct LogicalRect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Annotation {
    pub kind: String,
    #[serde(default)]
    pub x: f64,
    #[serde(default)]
    pub y: f64,
    #[serde(default)]
    pub w: f64,
    #[serde(default)]
    pub h: f64,
    #[serde(default)]
    pub x1: f64,
    #[serde(default)]
    pub y1: f64,
    #[serde(default)]
    pub x2: f64,
    #[serde(default)]
    pub y2: f64,
    #[serde(default)]
    pub points: Vec<[f64; 2]>,
    #[serde(default)]
    pub color: String,
    #[serde(default = "default_stroke")]
    pub stroke_width: f64,
    #[serde(default)]
    pub block_size: u32,
}

fn default_stroke() -> f64 {
    3.0
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportResult {
    pub ok: bool,
    pub action: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub saved_path: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub thumb_path: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pin_path: Option<String>,
    pub phys_w: u32,
    pub phys_h: u32,
    pub logical_w: u32,
    pub logical_h: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Maps a logical rectangle on a monitor to clamped physical pixel coordinates `(x, y, w, h)`.
pub fn logical_to_phys_rect(
    rect: LogicalRect,
    mon: &MonitorInfo,
    phys_w: u32,
    phys_h: u32,
) -> (u32, u32, u32, u32) {
    if phys_w == 0 || phys_h == 0 {
        return (0, 0, 0, 0);
    }
    let sx = if mon.logical_w > 0 {
        f64::from(phys_w) / f64::from(mon.logical_w)
    } else {
        mon.scale.max(1.0)
    };
    let sy = if mon.logical_h > 0 {
        f64::from(phys_h) / f64::from(mon.logical_h)
    } else {
        mon.scale.max(1.0)
    };

    let x0 = (rect.x * sx).round().clamp(0.0, f64::from(phys_w)) as u32;
    let y0 = (rect.y * sy).round().clamp(0.0, f64::from(phys_h)) as u32;
    let x1 = ((rect.x + rect.w) * sx)
        .round()
        .clamp(f64::from(x0), f64::from(phys_w)) as u32;
    let y1 = ((rect.y + rect.h) * sy)
        .round()
        .clamp(f64::from(y0), f64::from(phys_h)) as u32;

    let w = x1.saturating_sub(x0).max(1).min(phys_w.saturating_sub(x0));
    let h = y1.saturating_sub(y0).max(1).min(phys_h.saturating_sub(y0));
    (x0, y0, w, h)
}

pub fn crop_rgba(
    src: &[u8],
    src_w: u32,
    src_h: u32,
    cx: u32,
    cy: u32,
    cw: u32,
    ch: u32,
) -> Vec<u8> {
    let mut dst = vec![0u8; (cw as usize) * (ch as usize) * 4];
    for row in 0..ch as usize {
        let sy = cy as usize + row;
        if sy >= src_h as usize {
            break;
        }
        let s_off = (sy * src_w as usize + cx as usize) * 4;
        let d_off = row * (cw as usize) * 4;
        let len = ((cw as usize).min((src_w as usize).saturating_sub(cx as usize))) * 4;
        if s_off + len <= src.len() && d_off + len <= dst.len() {
            dst[d_off..d_off + len].copy_from_slice(&src[s_off..s_off + len]);
        }
    }
    dst
}

#[inline]
fn blend_pixel(buf: &mut [u8], w: u32, h: u32, x: i32, y: i32, r: u8, g: u8, b: u8, alpha: f32) {
    if x < 0 || y < 0 || x >= w as i32 || y >= h as i32 || alpha <= 0.0 {
        return;
    }
    let a = alpha.clamp(0.0, 1.0);
    let idx = (y as usize * w as usize + x as usize) * 4;
    if idx + 3 >= buf.len() {
        return;
    }
    let inv = 1.0 - a;
    buf[idx] = (f32::from(r) * a + f32::from(buf[idx]) * inv).round() as u8;
    buf[idx + 1] = (f32::from(g) * a + f32::from(buf[idx + 1]) * inv).round() as u8;
    buf[idx + 2] = (f32::from(b) * a + f32::from(buf[idx + 2]) * inv).round() as u8;
    buf[idx + 3] = 255;
}

/// Mosaic pixelation censor inside `[x0..x1, y0..y1]`.
pub fn apply_pixelate(buf: &mut [u8], w: u32, h: u32, rx: i32, ry: i32, rw: i32, rh: i32, block: u32) {
    if w == 0 || h == 0 || rw <= 0 || rh <= 0 {
        return;
    }
    let bs = block.max(4) as i32;
    let x0 = rx.clamp(0, w as i32);
    let y0 = ry.clamp(0, h as i32);
    let x1 = (rx + rw).clamp(x0, w as i32);
    let y1 = (ry + rh).clamp(y0, h as i32);

    let mut by = y0;
    while by < y1 {
        let by_end = (by + bs).min(y1);
        let mut bx = x0;
        while bx < x1 {
            let bx_end = (bx + bs).min(x1);
            let mut sr = 0u64;
            let mut sg = 0u64;
            let mut sb = 0u64;
            let mut cnt = 0u64;
            for y in by..by_end {
                for x in bx..bx_end {
                    let idx = (y as usize * w as usize + x as usize) * 4;
                    if idx + 2 < buf.len() {
                        sr += u64::from(buf[idx]);
                        sg += u64::from(buf[idx + 1]);
                        sb += u64::from(buf[idx + 2]);
                        cnt += 1;
                    }
                }
            }
            if cnt > 0 {
                let ar = (sr / cnt) as u8;
                let ag = (sg / cnt) as u8;
                let ab = (sb / cnt) as u8;
                for y in by..by_end {
                    for x in bx..bx_end {
                        let idx = (y as usize * w as usize + x as usize) * 4;
                        if idx + 3 < buf.len() {
                            buf[idx] = ar;
                            buf[idx + 1] = ag;
                            buf[idx + 2] = ab;
                            buf[idx + 3] = 255;
                        }
                    }
                }
            }
            bx = bx_end;
        }
        by = by_end;
    }
}

/// Fast 2-pass separable box blur (repeated twice for smooth secret redaction).
pub fn apply_blur(buf: &mut [u8], w: u32, h: u32, rx: i32, ry: i32, rw: i32, rh: i32, radius: i32) {
    if w == 0 || h == 0 || rw <= 0 || rh <= 0 {
        return;
    }
    let rad = radius.clamp(2, 32);
    let x0 = rx.clamp(0, w as i32) as usize;
    let y0 = ry.clamp(0, h as i32) as usize;
    let x1 = (rx + rw).clamp(x0 as i32, w as i32) as usize;
    let y1 = (ry + rh).clamp(y0 as i32, h as i32) as usize;
    let bw = x1.saturating_sub(x0);
    let bh = y1.saturating_sub(y0);
    if bw < 2 || bh < 2 {
        return;
    }

    let mut region = vec![0u8; bw * bh * 4];
    for row in 0..bh {
        let s = ((y0 + row) * w as usize + x0) * 4;
        let d = row * bw * 4;
        region[d..d + bw * 4].copy_from_slice(&buf[s..s + bw * 4]);
    }
    let mut temp = vec![0u8; bw * bh * 4];

    for _pass in 0..2 {
        // Horizontal pass
        for y in 0..bh {
            for x in 0..bw {
                let mut sr = 0u32;
                let mut sg = 0u32;
                let mut sb = 0u32;
                let mut cnt = 0u32;
                let lo = (x as i32 - rad).max(0) as usize;
                let hi = (x as i32 + rad).min(bw as i32 - 1) as usize;
                for kx in lo..=hi {
                    let i = (y * bw + kx) * 4;
                    sr += u32::from(region[i]);
                    sg += u32::from(region[i + 1]);
                    sb += u32::from(region[i + 2]);
                    cnt += 1;
                }
                let o = (y * bw + x) * 4;
                temp[o] = (sr / cnt) as u8;
                temp[o + 1] = (sg / cnt) as u8;
                temp[o + 2] = (sb / cnt) as u8;
                temp[o + 3] = 255;
            }
        }
        // Vertical pass
        for y in 0..bh {
            let lo = (y as i32 - rad).max(0) as usize;
            let hi = (y as i32 + rad).min(bh as i32 - 1) as usize;
            for x in 0..bw {
                let mut sr = 0u32;
                let mut sg = 0u32;
                let mut sb = 0u32;
                let mut cnt = 0u32;
                for ky in lo..=hi {
                    let i = (ky * bw + x) * 4;
                    sr += u32::from(temp[i]);
                    sg += u32::from(temp[i + 1]);
                    sb += u32::from(temp[i + 2]);
                    cnt += 1;
                }
                let o = (y * bw + x) * 4;
                region[o] = (sr / cnt) as u8;
                region[o + 1] = (sg / cnt) as u8;
                region[o + 2] = (sb / cnt) as u8;
                region[o + 3] = 255;
            }
        }
    }

    for row in 0..bh {
        let d = ((y0 + row) * w as usize + x0) * 4;
        let s = row * bw * 4;
        buf[d..d + bw * 4].copy_from_slice(&region[s..s + bw * 4]);
    }
}

/// Translucent highlight marker rectangle.
pub fn apply_highlight(
    buf: &mut [u8],
    w: u32,
    h: u32,
    rx: i32,
    ry: i32,
    rw: i32,
    rh: i32,
    r: u8,
    g: u8,
    b: u8,
) {
    let x0 = rx.clamp(0, w as i32);
    let y0 = ry.clamp(0, h as i32);
    let x1 = (rx + rw).clamp(x0, w as i32);
    let y1 = (ry + rh).clamp(y0, h as i32);
    for y in y0..y1 {
        for x in x0..x1 {
            blend_pixel(buf, w, h, x, y, r, g, b, 0.36);
        }
    }
}

/// Anti-aliased capsule segment (distance-to-segment SDF) for crisp lines, arrows & freehand.
pub fn draw_aa_segment(
    buf: &mut [u8],
    w: u32,
    h: u32,
    x1: f64,
    y1: f64,
    x2: f64,
    y2: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
    alpha: f32,
) {
    if w == 0
        || h == 0
        || !x1.is_finite()
        || !y1.is_finite()
        || !x2.is_finite()
        || !y2.is_finite()
    {
        return;
    }
    let rad = (thickness * 0.5).max(0.75);
    let pad = rad + 1.5;
    let min_x = (x1.min(x2) - pad).floor().max(0.0) as i32;
    let max_x = (x1.max(x2) + pad).ceil().min(f64::from(w.saturating_sub(1))) as i32;
    let min_y = (y1.min(y2) - pad).floor().max(0.0) as i32;
    let max_y = (y1.max(y2) + pad).ceil().min(f64::from(h.saturating_sub(1))) as i32;

    let vx = x2 - x1;
    let vy = y2 - y1;
    let len_sq = vx * vx + vy * vy;

    for py in min_y..=max_y {
        for px in min_x..=max_x {
            let fx = f64::from(px) + 0.5;
            let fy = f64::from(py) + 0.5;
            let t = if len_sq > 1e-6 {
                (((fx - x1) * vx + (fy - y1) * vy) / len_sq).clamp(0.0, 1.0)
            } else {
                0.0
            };
            let dx = fx - (x1 + t * vx);
            let dy = fy - (y1 + t * vy);
            let dist = (dx * dx + dy * dy).sqrt();
            let cov = (rad + 0.5 - dist).clamp(0.0, 1.0) as f32;
            if cov > 0.0 {
                blend_pixel(buf, w, h, px, py, r, g, b, cov * alpha);
            }
        }
    }
}

pub fn draw_rect_outline(
    buf: &mut [u8],
    w: u32,
    h: u32,
    rx: f64,
    ry: f64,
    rw: f64,
    rh: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
) {
    let x1 = rx;
    let y1 = ry;
    let x2 = rx + rw;
    let y2 = ry + rh;
    draw_aa_segment(buf, w, h, x1, y1, x2, y1, thickness, r, g, b, 1.0);
    draw_aa_segment(buf, w, h, x2, y1, x2, y2, thickness, r, g, b, 1.0);
    draw_aa_segment(buf, w, h, x2, y2, x1, y2, thickness, r, g, b, 1.0);
    draw_aa_segment(buf, w, h, x1, y2, x1, y1, thickness, r, g, b, 1.0);
}

pub fn draw_arrow(
    buf: &mut [u8],
    w: u32,
    h: u32,
    x1: f64,
    y1: f64,
    x2: f64,
    y2: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
) {
    let dx = x2 - x1;
    let dy = y2 - y1;
    let len = (dx * dx + dy * dy).sqrt();
    if len < 1.0 {
        return;
    }
    let ux = dx / len;
    let uy = dy / len;
    let head_len = (thickness * 4.2).clamp(12.0, len * 0.45);
    let head_half_w = head_len * 0.48;

    let base_x = x2 - ux * head_len;
    let base_y = y2 - uy * head_len;
    draw_aa_segment(buf, w, h, x1, y1, base_x, base_y, thickness, r, g, b, 1.0);

    // Filled triangle arrowhead
    let px_n = -uy;
    let py_n = ux;
    let lx = base_x + px_n * head_half_w;
    let ly = base_y + py_n * head_half_w;
    let rx = base_x - px_n * head_half_w;
    let ry = base_y - py_n * head_half_w;

    let min_x = x2.min(lx).min(rx).floor().max(0.0) as i32;
    let max_x = x2.max(lx).max(rx).ceil().min(f64::from(w.saturating_sub(1))) as i32;
    let min_y = y2.min(ly).min(ry).floor().max(0.0) as i32;
    let max_y = y2.max(ly).max(ry).ceil().min(f64::from(h.saturating_sub(1))) as i32;

    let edge = |ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64| -> f64 {
        (cx - ax) * (by - ay) - (cy - ay) * (bx - ax)
    };
    let area = edge(x2, y2, lx, ly, rx, ry);
    if area.abs() > 1e-4 {
        for py in min_y..=max_y {
            for px in min_x..=max_x {
                let fx = f64::from(px) + 0.5;
                let fy = f64::from(py) + 0.5;
                let e1 = edge(x2, y2, lx, ly, fx, fy);
                let e2 = edge(lx, ly, rx, ry, fx, fy);
                let e3 = edge(rx, ry, x2, y2, fx, fy);
                let inside = if area > 0.0 {
                    e1 >= 0.0 && e2 >= 0.0 && e3 >= 0.0
                } else {
                    e1 <= 0.0 && e2 <= 0.0 && e3 <= 0.0
                };
                if inside {
                    blend_pixel(buf, w, h, px, py, r, g, b, 1.0);
                }
            }
        }
    }
    // Crisp AA edges around arrowhead
    draw_aa_segment(buf, w, h, x2, y2, lx, ly, 1.2, r, g, b, 1.0);
    draw_aa_segment(buf, w, h, x2, y2, rx, ry, 1.2, r, g, b, 1.0);
    draw_aa_segment(buf, w, h, lx, ly, rx, ry, 1.2, r, g, b, 1.0);
}

/// Freehand brush stroke rendered in physical coordinates with anti-aliased round caps & joins.
/// Single-point strokes render a crisp round dot; out-of-bounds or non-finite points never panic.
#[allow(clippy::too_many_arguments)]
pub fn draw_freehand(
    buf: &mut [u8],
    w: u32,
    h: u32,
    points: &[[f64; 2]],
    crop_x: f64,
    crop_y: f64,
    sx: f64,
    sy: f64,
    thickness: f64,
    r: u8,
    g: u8,
    b: u8,
) {
    if w == 0 || h == 0 || points.is_empty() {
        return;
    }
    if points.len() == 1 {
        let x = points[0][0] * sx - crop_x;
        let y = points[0][1] * sy - crop_y;
        draw_aa_segment(buf, w, h, x, y, x, y, thickness, r, g, b, 1.0);
        return;
    }
    for pair in points.windows(2) {
        let x1 = pair[0][0] * sx - crop_x;
        let y1 = pair[0][1] * sy - crop_y;
        let x2 = pair[1][0] * sx - crop_x;
        let y2 = pair[1][1] * sy - crop_y;
        draw_aa_segment(buf, w, h, x1, y1, x2, y2, thickness, r, g, b, 1.0);
    }
}

pub fn render_annotations(
    buf: &mut [u8],
    cw: u32,
    ch: u32,
    crop_x: u32,
    crop_y: u32,
    sx: f64,
    sy: f64,
    annotations: &[Annotation],
) {
    let scale = (sx + sy) * 0.5;
    let ox = f64::from(crop_x);
    let oy = f64::from(crop_y);

    for ann in annotations {
        let (r, g, b, _) = parse_hex_color(&ann.color);
        let stroke = (ann.stroke_width * scale).max(1.5);
        match ann.kind.as_str() {
            "pixelate" => {
                let rx = (ann.x * sx - ox).round() as i32;
                let ry = (ann.y * sy - oy).round() as i32;
                let rw = (ann.w * sx).round() as i32;
                let rh = (ann.h * sy).round() as i32;
                let base_block = if ann.block_size > 0 {
                    f64::from(ann.block_size)
                } else {
                    14.0
                };
                let block = (base_block * scale).round().clamp(6.0, 48.0) as u32;
                apply_pixelate(buf, cw, ch, rx, ry, rw, rh, block);
            }
            "blur" => {
                let rx = (ann.x * sx - ox).round() as i32;
                let ry = (ann.y * sy - oy).round() as i32;
                let rw = (ann.w * sx).round() as i32;
                let rh = (ann.h * sy).round() as i32;
                let rad = (10.0 * scale).round().clamp(6.0, 26.0) as i32;
                apply_blur(buf, cw, ch, rx, ry, rw, rh, rad);
            }
            "highlight" => {
                let rx = (ann.x * sx - ox).round() as i32;
                let ry = (ann.y * sy - oy).round() as i32;
                let rw = (ann.w * sx).round() as i32;
                let rh = (ann.h * sy).round() as i32;
                apply_highlight(buf, cw, ch, rx, ry, rw, rh, r, g, b);
            }
            "rect" => {
                let rx = ann.x * sx - ox;
                let ry = ann.y * sy - oy;
                let rw = ann.w * sx;
                let rh = ann.h * sy;
                draw_rect_outline(buf, cw, ch, rx, ry, rw, rh, stroke, r, g, b);
            }
            "arrow" => {
                let x1 = ann.x1 * sx - ox;
                let y1 = ann.y1 * sy - oy;
                let x2 = ann.x2 * sx - ox;
                let y2 = ann.y2 * sy - oy;
                draw_arrow(buf, cw, ch, x1, y1, x2, y2, stroke, r, g, b);
            }
            "freehand" => {
                draw_freehand(buf, cw, ch, &ann.points, ox, oy, sx, sy, stroke, r, g, b);
            }
            _ => {}
        }
    }
}

fn composite_text_layer(dst: &mut [u8], cw: u32, ch: u32, text_layer_path: &str) {
    let path = Path::new(text_layer_path);
    if !path.exists() {
        return;
    }
    if let Ok(img) = image::open(path) {
        let rgba = img.to_rgba8();
        let tw = rgba.width();
        let th = rgba.height();
        let raw = rgba.as_raw();
        let min_w = cw.min(tw) as usize;
        let min_h = ch.min(th) as usize;
        for y in 0..min_h {
            for x in 0..min_w {
                let si = (y * tw as usize + x) * 4;
                let sa = f32::from(raw[si + 3]) / 255.0;
                if sa > 0.0 {
                    blend_pixel(dst, cw, ch, x as i32, y as i32, raw[si], raw[si + 1], raw[si + 2], sa);
                }
            }
        }
    }
    let _ = fs::remove_file(path);
}

pub fn default_screenshots_dir() -> PathBuf {
    if let Ok(pics) = env::var("XDG_PICTURES_DIR") {
        let trimmed = pics.trim();
        if !trimmed.is_empty() {
            return PathBuf::from(trimmed).join("Screenshots");
        }
    }
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(home).join("Pictures").join("Screenshots")
}

pub fn unique_screenshot_path(dir: &Path) -> PathBuf {
    let ts = formatted_timestamp();
    let first = dir.join(format!("shot-{ts}.png"));
    if !first.exists() {
        return first;
    }
    for n in 1..1000u32 {
        let cand = dir.join(format!("shot-{ts}-{n}.png"));
        if !cand.exists() {
            return cand;
        }
    }
    dir.join(format!("shot-{ts}-{}.png", std::process::id()))
}

/// Copies an existing PNG file (e.g. a pinned screenshot) into `$XDG_PICTURES_DIR/Screenshots/shot-YYYY-MM-DD_HH-MM-SS.png`.
pub fn save_existing_png(source_path: &str) -> Result<String, String> {
    let src = Path::new(source_path);
    if !src.is_file() {
        return Err(format!("source file not found: {source_path}"));
    }
    let dir = default_screenshots_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("mkdir {}: {e}", dir.display()))?;
    let dst = unique_screenshot_path(&dir);
    fs::copy(src, &dst).map_err(|e| format!("copy to {}: {e}", dst.display()))?;
    Ok(dst.to_string_lossy().to_string())
}

fn formatted_timestamp() -> String {
    let mut now: libc::time_t = 0;
    unsafe {
        libc::time(&mut now);
    }
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe {
        libc::localtime_r(&now, &mut tm);
    }
    format!(
        "{:04}-{:02}-{:02}_{:02}-{:02}-{:02}",
        tm.tm_year + 1900,
        tm.tm_mon + 1,
        tm.tm_mday,
        tm.tm_hour,
        tm.tm_min,
        tm.tm_sec
    )
}

fn write_standard_png(path: &Path, width: u32, height: u32, rgba: &[u8]) -> Result<(), String> {
    let file = File::create(path).map_err(|e| format!("create {}: {e}", path.display()))?;
    let writer = BufWriter::new(file);
    let enc = PngEncoder::new_with_quality(writer, CompressionType::Default, FilterType::Adaptive);
    enc.write_image(rgba, width, height, ColorType::Rgba8.into())
        .map_err(|e| format!("encode png: {e}"))
}

pub fn export_region(
    src_rgba: &[u8],
    phys_w: u32,
    phys_h: u32,
    mon: &MonitorInfo,
    rect: LogicalRect,
    annotations: &[Annotation],
    text_layer_path: Option<&str>,
    action: &str,
) -> ExportResult {
    let (cx, cy, cw, ch) = logical_to_phys_rect(rect, mon, phys_w, phys_h);
    let sx = if mon.logical_w > 0 {
        f64::from(phys_w) / f64::from(mon.logical_w)
    } else {
        mon.scale.max(1.0)
    };
    let sy = if mon.logical_h > 0 {
        f64::from(phys_h) / f64::from(mon.logical_h)
    } else {
        mon.scale.max(1.0)
    };
    let logical_w = (f64::from(cw) / sx).round().max(1.0) as u32;
    let logical_h = (f64::from(ch) / sy).round().max(1.0) as u32;

    let mut cropped = crop_rgba(src_rgba, phys_w, phys_h, cx, cy, cw, ch);
    render_annotations(&mut cropped, cw, ch, cx, cy, sx, sy, annotations);
    if let Some(tp) = text_layer_path {
        if !tp.trim().is_empty() {
            composite_text_layer(&mut cropped, cw, ch, tp);
        }
    }

    let mut saved_path: Option<String> = None;
    let mut thumb_path: Option<String> = None;
    let mut pin_path: Option<String> = None;

    if action == "save" || action == "copy_and_save" {
        let dir = default_screenshots_dir();
        if let Err(e) = fs::create_dir_all(&dir) {
            return ExportResult {
                ok: false,
                action: action.to_string(),
                saved_path: None,
                thumb_path: None,
                pin_path: None,
                phys_w: cw,
                phys_h: ch,
                logical_w,
                logical_h,
                error: Some(format!("mkdir {}: {e}", dir.display())),
            };
        }
        let target = unique_screenshot_path(&dir);
        if let Err(e) = write_standard_png(&target, cw, ch, &cropped) {
            return ExportResult {
                ok: false,
                action: action.to_string(),
                saved_path: None,
                thumb_path: None,
                pin_path: None,
                phys_w: cw,
                phys_h: ch,
                logical_w,
                logical_h,
                error: Some(e),
            };
        }
        saved_path = Some(target.to_string_lossy().to_string());
        thumb_path = saved_path.clone();
    }

    if action == "copy" || action == "copy_and_save" {
        let tmp = unique_runtime_png("qsua-shot-copy");
        let write_res = if let Some(ref sp) = saved_path {
            clip_d::set_image_from_path(sp, "image/png")
        } else {
            match write_fast_png(&tmp, cw, ch, &cropped) {
                Ok(()) => {
                    let r = clip_d::set_image_from_path(&tmp.to_string_lossy(), "image/png");
                    let _ = fs::remove_file(&tmp);
                    r
                }
                Err(e) => Err(e),
            }
        };
        match write_res {
            Ok(val) => {
                if let Some(tp) = val
                    .get("entry")
                    .and_then(|e| e.get("thumbPath"))
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
                {
                    thumb_path = Some(tp.to_string());
                }
            }
            Err(e) => {
                return ExportResult {
                    ok: false,
                    action: action.to_string(),
                    saved_path,
                    thumb_path,
                    pin_path: None,
                    phys_w: cw,
                    phys_h: ch,
                    logical_w,
                    logical_h,
                    error: Some(format!("clipboard copy failed: {e}")),
                };
            }
        }
    }

    if action == "pin" {
        let target = unique_runtime_png("qsua-pin");
        if let Err(e) = write_fast_png(&target, cw, ch, &cropped) {
            return ExportResult {
                ok: false,
                action: action.to_string(),
                saved_path: None,
                thumb_path: None,
                pin_path: None,
                phys_w: cw,
                phys_h: ch,
                logical_w,
                logical_h,
                error: Some(e),
            };
        }
        let s = target.to_string_lossy().to_string();
        pin_path = Some(s.clone());
        thumb_path = Some(s);
    }

    ExportResult {
        ok: true,
        action: action.to_string(),
        saved_path,
        thumb_path,
        pin_path,
        phys_w: cw,
        phys_h: ch,
        logical_w,
        logical_h,
        error: None,
    }
}
