use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct QrPoint {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct QrMatch {
    pub payload: String,
    pub kind: String,
    pub bounds: Vec<QrPoint>,
}

pub fn classify_payload(payload: &str) -> &'static str {
    let trimmed = payload.trim();
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        "url"
    } else if trimmed.starts_with("WIFI:") || trimmed.starts_with("wifi:") {
        "wifi"
    } else {
        "text"
    }
}

/// Scans an RGBA8 buffer (optionally cropped to a physical sub-rect) with `rqrr`
/// and maps detected QR corners back into logical screen coordinates.
pub fn scan_qr_rgba(
    rgba: &[u8],
    phys_w: u32,
    phys_h: u32,
    crop_x: u32,
    crop_y: u32,
    crop_w: u32,
    crop_h: u32,
    scale_x: f64,
    scale_y: f64,
) -> Vec<QrMatch> {
    if phys_w == 0 || phys_h == 0 || crop_w == 0 || crop_h == 0 {
        return Vec::new();
    }
    let cx = crop_x.min(phys_w.saturating_sub(1));
    let cy = crop_y.min(phys_h.saturating_sub(1));
    let cw = crop_w.min(phys_w.saturating_sub(cx));
    let ch = crop_h.min(phys_h.saturating_sub(cy));
    if cw < 16 || ch < 16 {
        return Vec::new();
    }

    let mut gray = vec![0u8; (cw as usize) * (ch as usize)];
    for row in 0..ch as usize {
        let src_row = ((cy as usize + row) * phys_w as usize + cx as usize) * 4;
        let dst_row = row * cw as usize;
        for col in 0..cw as usize {
            let si = src_row + col * 4;
            if si + 2 < rgba.len() {
                let r = u32::from(rgba[si]);
                let g = u32::from(rgba[si + 1]);
                let b = u32::from(rgba[si + 2]);
                gray[dst_row + col] = ((r * 77 + g * 150 + b * 29) >> 8) as u8;
            }
        }
    }

    let mut prepared = rqrr::PreparedImage::prepare_from_greyscale(
        cw as usize,
        ch as usize,
        |x, y| gray[y * cw as usize + x],
    );

    let inv_sx = if scale_x > 0.0 { 1.0 / scale_x } else { 1.0 };
    let inv_sy = if scale_y > 0.0 { 1.0 / scale_y } else { 1.0 };

    let mut out = Vec::new();
    for grid in prepared.detect_grids() {
        let bounds: Vec<QrPoint> = grid
            .bounds
            .iter()
            .map(|p| QrPoint {
                x: (f64::from(cx) + f64::from(p.x)) * inv_sx,
                y: (f64::from(cy) + f64::from(p.y)) * inv_sy,
            })
            .collect();
        if let Ok((_meta, content)) = grid.decode() {
            let kind = classify_payload(&content).to_string();
            out.push(QrMatch {
                payload: content,
                kind,
                bounds,
            });
        }
    }
    out
}
