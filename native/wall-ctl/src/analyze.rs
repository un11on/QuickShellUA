//! Fast wallpaper calm-zone analyzer (`wall.analyze`) for smart desktop widget placement.
//!
//! Downscales the wallpaper to ~384px wide using `PreserveAspectCrop` matching the target
//! monitor's aspect ratio, computes a 12x8 grid of local luminance variance + gradient energy,
//! and returns non-overlapping calm rectangles (`recommendedZones`) avoiding the TopBar margin.

use image::imageops::FilterType;
use image::{GenericImageView, RgbImage};
use serde::Serialize;
use std::path::Path;
use std::time::Instant;

const GRID_COLS: usize = 12;
const GRID_ROWS: usize = 8;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RecommendedZone {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    pub px_x: i32,
    pub px_y: i32,
    pub px_w: i32,
    pub px_h: i32,
    pub score: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalyzeResult {
    pub ok: bool,
    pub cols: usize,
    pub rows: usize,
    /// Normalized visual energy per cell (`0.0` = completely calm, `1.0` = high clutter).
    pub calm_map: Vec<f64>,
    pub recommended_zones: Vec<RecommendedZone>,
    pub elapsed_ms: u64,
}

/// Crop `img` with `PreserveAspectCrop` to match `target_w / target_h`, then resize to ~384px wide.
fn prepare_monitor_crop(img: &image::DynamicImage, monitor_w: u32, monitor_h: u32) -> RgbImage {
    let (iw, ih) = img.dimensions();
    if iw == 0 || ih == 0 {
        return RgbImage::new(GRID_COLS as u32, GRID_ROWS as u32);
    }
    let mw = monitor_w.max(1) as f64;
    let mh = monitor_h.max(1) as f64;
    let target_aspect = mw / mh;
    let src_aspect = iw as f64 / ih as f64;

    let (crop_x, crop_y, crop_w, crop_h) = if src_aspect > target_aspect {
        let cw = ((ih as f64) * target_aspect).round().clamp(1.0, iw as f64) as u32;
        ((iw.saturating_sub(cw)) / 2, 0, cw, ih)
    } else {
        let ch = ((iw as f64) / target_aspect).round().clamp(1.0, ih as f64) as u32;
        (0, (ih.saturating_sub(ch)) / 2, iw, ch)
    };

    let cropped = img.crop_imm(crop_x, crop_y, crop_w, crop_h);
    let out_w = 384u32;
    let out_h = ((out_w as f64 / target_aspect).round() as u32).clamp(96, 384);
    cropped
        .resize_exact(out_w, out_h, FilterType::Triangle)
        .to_rgb8()
}

/// Analyze an in-memory RGB image (already cropped to monitor aspect) and return calm map + zones.
pub fn analyze_rgb(
    rgb: &RgbImage,
    monitor_w: u32,
    monitor_h: u32,
    top_bar_px: u32,
) -> AnalyzeResult {
    let t0 = Instant::now();
    let w = rgb.width() as usize;
    let h = rgb.height() as usize;
    if w < GRID_COLS || h < GRID_ROWS {
        return AnalyzeResult {
            ok: false,
            cols: GRID_COLS,
            rows: GRID_ROWS,
            calm_map: vec![0.5; GRID_COLS * GRID_ROWS],
            recommended_zones: Vec::new(),
            elapsed_ms: t0.elapsed().as_millis() as u64,
        };
    }

    // Build luma buffer [0..1]
    let mut luma = vec![0.0f32; w * h];
    for (idx, p) in rgb.pixels().enumerate() {
        luma[idx] = (0.2126 * p[0] as f32 + 0.7152 * p[1] as f32 + 0.0722 * p[2] as f32) / 255.0;
    }

    let mut raw_energy = vec![0.0f64; GRID_COLS * GRID_ROWS];
    let mut max_e = 1e-6f64;

    for gr in 0..GRID_ROWS {
        let y0 = gr * h / GRID_ROWS;
        let y1 = ((gr + 1) * h / GRID_ROWS).min(h);
        for gc in 0..GRID_COLS {
            let x0 = gc * w / GRID_COLS;
            let x1 = ((gc + 1) * w / GRID_COLS).min(w);

            let mut sum = 0.0f64;
            let mut sum2 = 0.0f64;
            let mut grad = 0.0f64;
            let mut count = 0usize;

            for y in y0..y1 {
                let row = y * w;
                let row_next = (y + 1).min(h - 1) * w;
                for x in x0..x1 {
                    let v = luma[row + x] as f64;
                    sum += v;
                    sum2 += v * v;
                    let vx = luma[row + (x + 1).min(w - 1)] as f64;
                    let vy = luma[row_next + x] as f64;
                    grad += (vx - v).abs() + (vy - v).abs();
                    count += 1;
                }
            }

            if count > 0 {
                let n = count as f64;
                let mean = sum / n;
                let var = (sum2 / n - mean * mean).max(0.0);
                let g_mean = grad / n;
                let energy = var.sqrt() * 0.55 + g_mean * 1.45;
                raw_energy[gr * GRID_COLS + gc] = energy;
                if energy > max_e {
                    max_e = energy;
                }
            }
        }
    }

    // Normalize calm_map (0 = very calm, 1 = busy)
    let calm_map: Vec<f64> = raw_energy
        .iter()
        .map(|&e| ((e / max_e).clamp(0.0, 1.0) * 1000.0).round() / 1000.0)
        .collect();

    // Exclude top row(s) occupied by TopBar
    let top_frac = (top_bar_px as f64 / monitor_h.max(1) as f64).clamp(0.0, 0.25);
    let min_row = ((top_frac * GRID_ROWS as f64).ceil() as usize).clamp(1, GRID_ROWS - 2);

    // Score 3x2 candidate blocks on the 12x8 grid
    let bw = 3usize;
    let bh = 2usize;
    let mut candidates: Vec<(usize, usize, f64)> = Vec::new();
    for r in min_row..=(GRID_ROWS - bh) {
        for c in 0..=(GRID_COLS - bw) {
            let mut sum = 0.0;
            for dr in 0..bh {
                for dc in 0..bw {
                    sum += calm_map[(r + dr) * GRID_COLS + (c + dc)];
                }
            }
            let avg_noise = sum / (bw * bh) as f64;
            // Slight preference for outer columns (left/right aesthetic margins)
            let edge_bonus = if c == 0 || c + bw == GRID_COLS { 0.03 } else { 0.0 };
            let calmness = (1.0 - avg_noise + edge_bonus).clamp(0.0, 1.0);
            candidates.push((c, r, calmness));
        }
    }
    candidates.sort_by(|a, b| b.2.partial_cmp(&a.2).unwrap_or(std::cmp::Ordering::Equal));

    // Greedily pick up to 4 non-overlapping calm zones
    let mut chosen: Vec<(usize, usize, f64)> = Vec::new();
    for cand in candidates {
        let overlaps = chosen.iter().any(|&(cc, cr, _)| {
            cand.0 < cc + bw && cand.0 + bw > cc && cand.1 < cr + bh && cand.1 + bh > cr
        });
        if !overlaps {
            chosen.push(cand);
            if chosen.len() >= 4 {
                break;
            }
        }
    }

    let recommended_zones = chosen
        .into_iter()
        .map(|(c, r, score)| {
            let nx = c as f64 / GRID_COLS as f64;
            let ny = r as f64 / GRID_ROWS as f64;
            let nw = bw as f64 / GRID_COLS as f64;
            let nh = bh as f64 / GRID_ROWS as f64;
            RecommendedZone {
                x: (nx * 1000.0).round() / 1000.0,
                y: (ny * 1000.0).round() / 1000.0,
                w: (nw * 1000.0).round() / 1000.0,
                h: (nh * 1000.0).round() / 1000.0,
                px_x: (nx * monitor_w as f64).round() as i32,
                px_y: (ny * monitor_h as f64).round().max(top_bar_px as f64) as i32,
                px_w: (nw * monitor_w as f64).round() as i32,
                px_h: (nh * monitor_h as f64).round() as i32,
                score: (score * 1000.0).round() / 1000.0,
            }
        })
        .collect();

    AnalyzeResult {
        ok: true,
        cols: GRID_COLS,
        rows: GRID_ROWS,
        calm_map,
        recommended_zones,
        elapsed_ms: t0.elapsed().as_millis() as u64,
    }
}

pub fn analyze_file(
    path: &Path,
    monitor_w: u32,
    monitor_h: u32,
    top_bar_px: u32,
) -> Result<AnalyzeResult, String> {
    let img = image::open(path).map_err(|e| format!("open wallpaper {}: {e}", path.display()))?;
    let rgb = prepare_monitor_crop(&img, monitor_w, monitor_h);
    Ok(analyze_rgb(&rgb, monitor_w, monitor_h, top_bar_px))
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgb;

    #[test]
    fn picks_solid_half_over_noisy_half() {
        let mut img = RgbImage::new(384, 240);
        // Left half: checkerboard high-frequency noise; Right half: calm solid dark slate
        for y in 0..240u32 {
            for x in 0..384u32 {
                if x < 192 {
                    let v = if ((x + y) & 1) == 0 { 245 } else { 15 };
                    img.put_pixel(x, y, Rgb([v, v, v]));
                } else {
                    img.put_pixel(x, y, Rgb([28, 32, 44]));
                }
            }
        }
        let res = analyze_rgb(&img, 2560, 1600, 48);
        assert!(res.ok);
        assert!(!res.recommended_zones.is_empty());
        let best = &res.recommended_zones[0];
        assert!(
            best.x >= 0.5,
            "expected best calm zone on right solid half (x >= 0.5), got x={}",
            best.x
        );
        assert!(best.px_y >= 48, "expected zone below TopBar");
    }
}
