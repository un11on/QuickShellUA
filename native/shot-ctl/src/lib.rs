#![allow(clippy::too_many_arguments, clippy::manual_checked_ops)]

pub mod capture;
pub mod color;
pub mod ocr;
pub mod qr;
pub mod render;

use capture::{
    capture_screen, cleanup_stale_shots, unique_runtime_png, write_fast_png, TempFileGuard,
};
use color::sample_pixel_grid;
use qr::scan_qr_rgba;
use render::{export_region, logical_to_phys_rect, Annotation, LogicalRect};
use serde::Deserialize;
use serde_json::json;
use std::io::{self, BufRead, Write};
use std::path::Path;

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        print_usage();
        return 2;
    }

    match args[0].as_str() {
        "session" => cmd_session(&args[1..]),
        "capture" => cmd_capture(&args[1..]),
        "qr-file" => cmd_qr_file(&args[1..]),
        "ocr-file" => cmd_ocr_file(&args[1..]),
        "ocr" | "--ocr" => cmd_open_mode("ocr"),
        "ruler" | "--ruler" => cmd_open_mode("ruler"),
        "prelock" => {
            match capture::capture_prelock(400) {
                Ok(res) => {
                    println!("{}", serde_json::to_string(&res).unwrap_or_default());
                    0
                }
                Err(e) => {
                    eprintln!("shot-ctl prelock: {e}");
                    1
                }
            }
        }
        "prelock-cleanup" => {
            let gen = args.get(1).map(String::as_str);
            let n = capture::cleanup_prelock(gen);
            println!("{}", json!({ "removed": n }));
            0
        }
        "-h" | "--help" => {
            print_usage();
            0
        }
        other => {
            eprintln!("shot-ctl: unknown subcommand '{other}'");
            print_usage();
            2
        }
    }
}

fn print_usage() {
    println!("qsua shot — native Wayland screenshot studio, color picker, QR, OCR & pixel ruler");
    println!("  qsua shot session [--output <name>]          Interactive NDJSON session over stdio");
    println!("  qsua shot capture [--output <name>] --out <path>  One-shot capture to PNG");
    println!("  qsua shot qr-file <image_path>               Decode QR codes from image file");
    println!("  qsua shot ocr-file <image_path>              Run local tesseract OCR on image file");
    println!("  qsua shot --ocr                              Open interactive Text (OCR) overlay");
    println!("  qsua shot --ruler                            Open interactive Pixel Ruler overlay");
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct SessionCmd {
    cmd: String,
    #[serde(default)]
    x: f64,
    #[serde(default)]
    y: f64,
    #[serde(default = "default_grid")]
    grid: usize,
    #[serde(default)]
    rect: Option<LogicalRect>,
    #[serde(default)]
    annotations: Vec<Annotation>,
    #[serde(default)]
    text_layer_path: Option<String>,
    #[serde(default = "default_action")]
    action: String,
}

fn default_grid() -> usize {
    11
}

fn default_action() -> String {
    "copy".to_string()
}

fn emit_line(val: &serde_json::Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{val}");
    let _ = out.flush();
}

fn cmd_session(args: &[String]) -> i32 {
    cleanup_stale_shots();

    let mut output_name: Option<String> = None;
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--output" && i + 1 < args.len() {
            output_name = Some(args[i + 1].clone());
            i += 2;
            continue;
        }
        i += 1;
    }

    let frame = match capture_screen(output_name.as_deref()) {
        Ok(f) => f,
        Err(e) => {
            emit_line(&json!({ "type": "error", "error": e }));
            return 1;
        }
    };

    let freeze_path = unique_runtime_png("qsua-shot");
    if let Err(e) = write_fast_png(&freeze_path, frame.width, frame.height, &frame.rgba) {
        emit_line(&json!({ "type": "error", "error": e }));
        return 1;
    }
    let _guard = TempFileGuard::new(freeze_path.clone());

    emit_line(&json!({
        "type": "ready",
        "imagePath": freeze_path.to_string_lossy(),
        "monitor": frame.monitor,
        "windows": frame.windows,
    }));

    let sx = if frame.monitor.logical_w > 0 {
        f64::from(frame.width) / f64::from(frame.monitor.logical_w)
    } else {
        frame.monitor.scale.max(1.0)
    };
    let sy = if frame.monitor.logical_h > 0 {
        f64::from(frame.height) / f64::from(frame.monitor.logical_h)
    } else {
        frame.monitor.scale.max(1.0)
    };

    let stdin = io::stdin();
    for line in stdin.lock().lines() {
        let Ok(raw) = line else { break };
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Ok(req) = serde_json::from_str::<SessionCmd>(trimmed) else {
            emit_line(&json!({ "type": "error", "error": "invalid command JSON" }));
            continue;
        };

        match req.cmd.as_str() {
            "pixel" => {
                let sample = sample_pixel_grid(
                    &frame.rgba,
                    frame.width,
                    frame.height,
                    f64::from(frame.monitor.logical_w),
                    f64::from(frame.monitor.logical_h),
                    req.x,
                    req.y,
                    req.grid,
                );
                emit_line(&json!({
                    "type": "pixel",
                    "x": sample.x,
                    "y": sample.y,
                    "hex": sample.hex,
                    "rgb": sample.rgb,
                    "oklch": sample.oklch,
                    "gridSize": sample.grid_size,
                    "grid": sample.grid,
                }));
            }
            "qr" => {
                let (cx, cy, cw, ch) = match req.rect {
                    Some(r) => logical_to_phys_rect(r, &frame.monitor, frame.width, frame.height),
                    None => (0, 0, frame.width, frame.height),
                };
                let matches = scan_qr_rgba(&frame.rgba, frame.width, frame.height, cx, cy, cw, ch, sx, sy);
                emit_line(&json!({
                    "type": "qr",
                    "matches": matches,
                }));
            }
            "ocr" => {
                let (cx, cy, cw, ch) = match req.rect {
                    Some(r) => logical_to_phys_rect(r, &frame.monitor, frame.width, frame.height),
                    None => (0, 0, frame.width, frame.height),
                };
                let res = ocr::ocr_rgba_region(&frame.rgba, frame.width, frame.height, cx, cy, cw, ch);
                emit_line(&json!({
                    "type": "ocr",
                    "ok": res.ok,
                    "text": res.text,
                    "lang": res.lang,
                    "chars": res.chars,
                    "missing": res.missing,
                    "error": res.error,
                    "installHint": res.install_hint,
                }));
            }
            "export" => {
                let rect = req.rect.unwrap_or(LogicalRect {
                    x: 0.0,
                    y: 0.0,
                    w: f64::from(frame.monitor.logical_w),
                    h: f64::from(frame.monitor.logical_h),
                });
                let res = export_region(
                    &frame.rgba,
                    frame.width,
                    frame.height,
                    &frame.monitor,
                    rect,
                    &req.annotations,
                    req.text_layer_path.as_deref(),
                    &req.action,
                );
                emit_line(&json!({
                    "type": "exported",
                    "ok": res.ok,
                    "action": res.action,
                    "savedPath": res.saved_path,
                    "thumbPath": res.thumb_path,
                    "pinPath": res.pin_path,
                    "physW": res.phys_w,
                    "physH": res.phys_h,
                    "logicalW": res.logical_w,
                    "logicalH": res.logical_h,
                    "error": res.error,
                }));
            }
            "quit" | "exit" => break,
            other => {
                emit_line(&json!({ "type": "error", "error": format!("unknown cmd: {other}") }));
            }
        }
    }

    0
}

fn cmd_capture(args: &[String]) -> i32 {
    let mut output_name: Option<String> = None;
    let mut out_path: Option<String> = None;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--output" if i + 1 < args.len() => {
                output_name = Some(args[i + 1].clone());
                i += 2;
            }
            "--out" | "-o" if i + 1 < args.len() => {
                out_path = Some(args[i + 1].clone());
                i += 2;
            }
            _ => i += 1,
        }
    }
    let Some(target) = out_path else {
        eprintln!("shot-ctl: capture requires --out <path>");
        return 2;
    };

    match capture_screen(output_name.as_deref()) {
        Ok(frame) => match write_fast_png(Path::new(&target), frame.width, frame.height, &frame.rgba)
        {
            Ok(()) => {
                println!(
                    "{}",
                    json!({
                        "ok": true,
                        "path": target,
                        "physW": frame.width,
                        "physH": frame.height,
                        "monitor": frame.monitor,
                    })
                );
                0
            }
            Err(e) => {
                println!("{}", json!({ "ok": false, "error": e }));
                1
            }
        },
        Err(e) => {
            println!("{}", json!({ "ok": false, "error": e }));
            1
        }
    }
}

fn cmd_qr_file(args: &[String]) -> i32 {
    let Some(path) = args.first() else {
        eprintln!("shot-ctl: qr-file requires <image_path>");
        return 2;
    };
    let img = match image::open(path) {
        Ok(i) => i.to_rgba8(),
        Err(e) => {
            println!("{}", json!({ "ok": false, "error": format!("open image: {e}") }));
            return 1;
        }
    };
    let w = img.width();
    let h = img.height();
    let matches = scan_qr_rgba(img.as_raw(), w, h, 0, 0, w, h, 1.0, 1.0);
    println!("{}", json!({ "ok": true, "matches": matches }));
    0
}

fn cmd_ocr_file(args: &[String]) -> i32 {
    let Some(path) = args.first() else {
        eprintln!("shot-ctl: ocr-file requires <image_path>");
        return 2;
    };
    let img = match image::open(path) {
        Ok(i) => i.to_rgba8(),
        Err(e) => {
            println!("{}", json!({ "ok": false, "error": format!("open image: {e}") }));
            return 1;
        }
    };
    let w = img.width();
    let h = img.height();
    let res = ocr::ocr_rgba_region(img.as_raw(), w, h, 0, 0, w, h);
    println!("{}", serde_json::to_string(&res).unwrap_or_default());
    if res.ok { 0 } else { 1 }
}

fn cmd_open_mode(mode: &str) -> i32 {
    let status = std::process::Command::new("quickshell")
        .args(["ipc", "call", "shot", "open", mode])
        .status();
    match status {
        Ok(s) if s.success() => 0,
        Ok(s) => s.code().unwrap_or(1),
        Err(e) => {
            eprintln!("shot-ctl: failed to invoke quickshell ipc ({mode}): {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::capture::{convert_shm_to_rgba, MonitorInfo, ShmPixelFormat};
    use crate::color::{rgb_to_hex, rgb_to_oklch, sample_pixel_grid};
    use crate::render::{
        apply_blur, apply_highlight, apply_pixelate, draw_arrow, draw_rect_outline,
        logical_to_phys_rect, render_annotations, Annotation, LogicalRect,
    };

    #[test]
    fn renders_freehand_dot_polyline_and_out_of_bounds() {
        // HiDPI 1.6x, crop origin at physical (160, 80), size 120x100
        let cw = 120u32;
        let ch = 100u32;
        let crop_x = 160u32;
        let crop_y = 80u32;
        let sx = 1.6;
        let sy = 1.6;

        // 1. Single-point click -> crisp round dot at physical (32, 32)
        // logical (120, 70) * 1.6 = (192, 112) -> minus (160, 80) = (32, 32)
        let mut buf_dot = vec![0u8; (cw * ch * 4) as usize];
        let dot_ann = Annotation {
            kind: "freehand".to_string(),
            x: 0.0,
            y: 0.0,
            w: 0.0,
            h: 0.0,
            x1: 0.0,
            y1: 0.0,
            x2: 0.0,
            y2: 0.0,
            points: vec![[120.0, 70.0]],
            color: "#FF3366".to_string(),
            stroke_width: 6.0,
            block_size: 0,
        };
        render_annotations(&mut buf_dot, cw, ch, crop_x, crop_y, sx, sy, &[dot_ann]);
        let center_idx = ((32 * cw + 32) * 4) as usize;
        assert_eq!(buf_dot[center_idx], 0xFF);
        assert_eq!(buf_dot[center_idx + 1], 0x33);
        assert_eq!(buf_dot[center_idx + 2], 0x66);
        // Far outside the dot stays untouched
        let far_idx = ((5 * cw + 5) * 4) as usize;
        assert_eq!(&buf_dot[far_idx..far_idx + 4], &[0, 0, 0, 0]);

        // 2. Multi-point sharp polyline: compare thin vs thick stroke widths
        let poly_pts = vec![
            [110.0, 60.0], // phys (16, 16)
            [140.0, 60.0], // phys (64, 16)
            [125.0, 90.0], // phys (40, 64) — sharp turn at (64, 16)
        ];
        let make_poly = |sw: f64| Annotation {
            kind: "freehand".to_string(),
            x: 0.0,
            y: 0.0,
            w: 0.0,
            h: 0.0,
            x1: 0.0,
            y1: 0.0,
            x2: 0.0,
            y2: 0.0,
            points: poly_pts.clone(),
            color: "#00FF88".to_string(),
            stroke_width: sw,
            block_size: 0,
        };
        let mut buf_thin = vec![0u8; (cw * ch * 4) as usize];
        let mut buf_thick = vec![0u8; (cw * ch * 4) as usize];
        render_annotations(&mut buf_thin, cw, ch, crop_x, crop_y, sx, sy, &[make_poly(2.0)]);
        render_annotations(&mut buf_thick, cw, ch, crop_x, crop_y, sx, sy, &[make_poly(8.0)]);

        // Vertex at phys (64, 16) must be solidly painted without gaps
        let v_idx = ((16 * cw + 64) * 4) as usize;
        assert_eq!(buf_thick[v_idx + 1], 0xFF);
        assert_eq!(buf_thick[v_idx + 2], 0x88);

        let painted_thin = buf_thin.chunks_exact(4).filter(|p| p[1] > 0).count();
        let painted_thick = buf_thick.chunks_exact(4).filter(|p| p[1] > 0).count();
        assert!(painted_thin > 30);
        assert!(painted_thick > painted_thin * 2);

        // 3. Out-of-bounds & non-finite coordinates must not panic
        let mut buf_oob = vec![0u8; (cw * ch * 4) as usize];
        let oob_ann = Annotation {
            kind: "freehand".to_string(),
            x: 0.0,
            y: 0.0,
            w: 0.0,
            h: 0.0,
            x1: 0.0,
            y1: 0.0,
            x2: 0.0,
            y2: 0.0,
            points: vec![
                [-500.0, -500.0],
                [120.0, 70.0],
                [9999.0, 9999.0],
                [f64::NAN, 70.0],
            ],
            color: "#FFFFFF".to_string(),
            stroke_width: 4.0,
            block_size: 0,
        };
        render_annotations(&mut buf_oob, cw, ch, crop_x, crop_y, sx, sy, &[oob_ann]);
        assert!(buf_oob.chunks_exact(4).any(|p| p[0] > 0));
    }

    #[test]
    fn pixelate_overwrites_target_region_and_preserves_outside_and_clamps_bounds() {
        let w = 32u32;
        let h = 32u32;
        let mut buf = vec![0u8; (w * h * 4) as usize];
        // Fill checkerboard inside [8..24, 8..24] and distinct gradient outside
        for y in 0..h {
            for x in 0..w {
                let idx = ((y * w + x) * 4) as usize;
                if (8..24).contains(&x) && (8..24).contains(&y) {
                    let bright = (x + y) % 2 == 0;
                    buf[idx] = if bright { 200 } else { 40 };
                    buf[idx + 1] = if bright { 100 } else { 20 };
                    buf[idx + 2] = if bright { 60 } else { 180 };
                    buf[idx + 3] = 255;
                } else {
                    buf[idx] = (x * 7) as u8;
                    buf[idx + 1] = (y * 7) as u8;
                    buf[idx + 2] = ((x + y) * 3) as u8;
                    buf[idx + 3] = 255;
                }
            }
        }
        let orig = buf.clone();

        let ann = Annotation {
            kind: "pixelate".to_string(),
            x: 8.0,
            y: 8.0,
            w: 16.0,
            h: 16.0,
            x1: 0.0,
            y1: 0.0,
            x2: 0.0,
            y2: 0.0,
            points: Vec::new(),
            color: String::new(),
            stroke_width: 3.0,
            block_size: 8,
        };
        render_annotations(&mut buf, w, h, 0, 0, 1.0, 1.0, &[ann]);

        // Inside block [8..16, 8..16]: all pixels must be overwritten with the exact average (120, 60, 120, 255)
        for y in 8..16 {
            for x in 8..16 {
                let idx = ((y * w + x) * 4) as usize;
                assert_eq!(&buf[idx..idx + 4], &[120, 60, 120, 255]);
            }
        }
        // Outside [8..24, 8..24]: pixels must remain 100% untouched
        for y in 0..h {
            for x in 0..w {
                if (8..24).contains(&x) && (8..24).contains(&y) {
                    continue;
                }
                let idx = ((y * w + x) * 4) as usize;
                assert_eq!(&buf[idx..idx + 4], &orig[idx..idx + 4]);
            }
        }

        // Out-of-bounds / negative / zero dimensions must clamp cleanly without panic
        apply_pixelate(&mut buf, w, h, -10, -10, 16, 16, 8);
        apply_pixelate(&mut buf, w, h, 26, 26, 50, 50, 16);
        apply_pixelate(&mut buf, w, h, 10, 10, 0, 0, 8);
    }

    #[test]
    fn converts_argb8888_and_xbgr8888_with_y_invert() {
        // 2x2 ARGB8888 (little-endian B,G,R,A): top-left red, bottom-right blue
        let raw_argb = vec![
            0, 0, 255, 255, 0, 255, 0, 255, // row 0: red, green
            255, 0, 0, 255, 10, 20, 30, 128, // row 1: blue, (30,20,10,128)
        ];
        let rgba = convert_shm_to_rgba(&raw_argb, 2, 2, 8, ShmPixelFormat::Argb8888, true);
        // After Y_INVERT, row 0 is old row 1 (blue first)
        assert_eq!(&rgba[0..4], &[0, 0, 255, 255]);
        assert_eq!(&rgba[4..8], &[30, 20, 10, 128]);
        assert_eq!(&rgba[8..12], &[255, 0, 0, 255]);

        let raw_xbgr = vec![12, 34, 56, 0];
        let rgba2 = convert_shm_to_rgba(&raw_xbgr, 1, 1, 4, ShmPixelFormat::Xbgr8888, false);
        assert_eq!(&rgba2[0..4], &[12, 34, 56, 255]);
    }

    #[test]
    fn maps_logical_to_physical_at_fractional_scale_1_6() {
        let mon = MonitorInfo {
            name: "eDP-1".to_string(),
            x: 0,
            y: 0,
            logical_w: 1600,
            logical_h: 1000,
            phys_w: 2560,
            phys_h: 1600,
            scale: 1.6,
        };
        let (x, y, w, h) = logical_to_phys_rect(
            LogicalRect {
                x: 100.0,
                y: 50.0,
                w: 500.0,
                h: 250.0,
            },
            &mon,
            2560,
            1600,
        );
        assert_eq!((x, y, w, h), (160, 80, 800, 400));

        // Out-of-bounds clamp must not panic
        let (cx, cy, cw, ch) = logical_to_phys_rect(
            LogicalRect {
                x: -50.0,
                y: 990.0,
                w: 3000.0,
                h: 500.0,
            },
            &mon,
            2560,
            1600,
        );
        assert_eq!(cx, 0);
        assert!(cy < 1600);
        assert!(cx + cw <= 2560);
        assert!(cy + ch <= 1600);
    }

    #[test]
    fn rgb_to_hex_and_oklch_and_pixel_grid() {
        assert_eq!(rgb_to_hex(240, 137, 80), "#F08950");
        let oklch = rgb_to_oklch(240, 137, 80);
        assert!(oklch.starts_with("oklch(0.7") && oklch.ends_with(')'));
        assert_eq!(rgb_to_oklch(255, 255, 255), "oklch(1.00 0.00 0)");
        assert_eq!(rgb_to_oklch(0, 0, 0), "oklch(0.00 0.00 0)");

        let mut img = vec![20u8; 40 * 40 * 4];
        let idx = (20 * 40 + 20) * 4;
        img[idx] = 240;
        img[idx + 1] = 137;
        img[idx + 2] = 80;
        img[idx + 3] = 255;

        let sample = sample_pixel_grid(&img, 40, 40, 25.0, 25.0, 12.5, 12.5, 11);
        assert_eq!(sample.hex, "#F08950");
        assert_eq!(sample.grid_size, 11);
        assert_eq!(sample.grid.len(), 121);
        assert_eq!(sample.grid[60], "#F08950");
    }

    #[test]
    fn render_primitives_handle_edges_without_panic() {
        let mut buf = vec![128u8; 64 * 64 * 4];
        apply_pixelate(&mut buf, 64, 64, -10, -10, 40, 40, 8);
        apply_blur(&mut buf, 64, 64, 10, 10, 80, 80, 6);
        apply_highlight(&mut buf, 64, 64, -5, 20, 90, 16, 255, 220, 50);
        draw_rect_outline(&mut buf, 64, 64, -4.0, -4.0, 80.0, 80.0, 3.0, 255, 0, 0);
        draw_arrow(&mut buf, 64, 64, 5.0, 5.0, 60.0, 60.0, 3.0, 0, 255, 0);
        assert_eq!(buf.len(), 64 * 64 * 4);
    }

    #[test]
    fn qr_scanner_handles_blank_and_classify() {
        let blank = vec![255u8; 64 * 64 * 4];
        let matches = scan_qr_rgba(&blank, 64, 64, 0, 0, 64, 64, 1.0, 1.0);
        assert!(matches.is_empty());
        assert_eq!(qr::classify_payload("https://github.com/un11on"), "url");
        assert_eq!(qr::classify_payload("WIFI:T:WPA;S:Net;P:123;;"), "wifi");
        assert_eq!(qr::classify_payload("hello"), "text");
    }
}
