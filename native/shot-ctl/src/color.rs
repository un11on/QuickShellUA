use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PixelSample {
    pub x: u32,
    pub y: u32,
    pub hex: String,
    pub rgb: String,
    pub oklch: String,
    pub grid_size: usize,
    pub grid: Vec<String>,
}

pub fn rgb_to_hex(r: u8, g: u8, b: u8) -> String {
    format!("#{r:02X}{g:02X}{b:02X}")
}

pub fn rgb_to_rgb_css(r: u8, g: u8, b: u8) -> String {
    format!("rgb({r}, {g}, {b})")
}

fn srgb_to_linear(c: u8) -> f64 {
    let v = f64::from(c) / 255.0;
    if v <= 0.04045 {
        v / 12.92
    } else {
        ((v + 0.055) / 1.055).powf(2.4)
    }
}

/// Converts sRGB `(r, g, b)` to CSS `oklch(L C H)` format (e.g. `oklch(0.71 0.14 48)`).
pub fn rgb_to_oklch(r: u8, g: u8, b: u8) -> String {
    let lr = srgb_to_linear(r);
    let lg = srgb_to_linear(g);
    let lb = srgb_to_linear(b);

    let l = (0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb).cbrt();
    let m = (0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb).cbrt();
    let s = (0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb).cbrt();

    let ok_l = (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s).clamp(0.0, 1.0);
    let ok_a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    let ok_b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;

    let c = (ok_a * ok_a + ok_b * ok_b).sqrt();
    let h = if c < 1e-4 {
        0.0
    } else {
        let mut deg = ok_b.atan2(ok_a).to_degrees();
        if deg < 0.0 {
            deg += 360.0;
        }
        deg
    };

    format!("oklch({ok_l:.2} {c:.2} {})", h.round() as i32)
}

/// Maps logical monitor coordinates `(lx, ly)` to physical pixel coordinates and samples
/// a `grid_size × grid_size` neighborhood around the center pixel.
pub fn sample_pixel_grid(
    rgba: &[u8],
    phys_w: u32,
    phys_h: u32,
    logical_w: f64,
    logical_h: f64,
    lx: f64,
    ly: f64,
    grid_size: usize,
) -> PixelSample {
    let gs = grid_size.clamp(3, 21) | 1; // ensure odd
    let sx = if logical_w > 0.0 {
        f64::from(phys_w) / logical_w
    } else {
        1.0
    };
    let sy = if logical_h > 0.0 {
        f64::from(phys_h) / logical_h
    } else {
        1.0
    };

    let cx = (lx * sx).round().clamp(0.0, f64::from(phys_w.saturating_sub(1))) as i32;
    let cy = (ly * sy).round().clamp(0.0, f64::from(phys_h.saturating_sub(1))) as i32;

    let sample_at = |px: i32, py: i32| -> (u8, u8, u8) {
        if phys_w == 0 || phys_h == 0 {
            return (0, 0, 0);
        }
        let x = px.clamp(0, phys_w as i32 - 1) as usize;
        let y = py.clamp(0, phys_h as i32 - 1) as usize;
        let idx = (y * phys_w as usize + x) * 4;
        if idx + 2 < rgba.len() {
            (rgba[idx], rgba[idx + 1], rgba[idx + 2])
        } else {
            (0, 0, 0)
        }
    };

    let (cr, cg, cb) = sample_at(cx, cy);
    let half = (gs / 2) as i32;
    let mut grid = Vec::with_capacity(gs * gs);
    for dy in -half..=half {
        for dx in -half..=half {
            let (r, g, b) = sample_at(cx + dx, cy + dy);
            grid.push(rgb_to_hex(r, g, b));
        }
    }

    PixelSample {
        x: cx.max(0) as u32,
        y: cy.max(0) as u32,
        hex: rgb_to_hex(cr, cg, cb),
        rgb: rgb_to_rgb_css(cr, cg, cb),
        oklch: rgb_to_oklch(cr, cg, cb),
        grid_size: gs,
        grid,
    }
}

pub fn parse_hex_color(hex: &str) -> (u8, u8, u8, u8) {
    let s = hex.trim().trim_start_matches('#');
    if s.len() == 6 {
        let r = u8::from_str_radix(&s[0..2], 16).unwrap_or(255);
        let g = u8::from_str_radix(&s[2..4], 16).unwrap_or(255);
        let b = u8::from_str_radix(&s[4..6], 16).unwrap_or(255);
        return (r, g, b, 255);
    }
    if s.len() == 8 {
        let a = u8::from_str_radix(&s[0..2], 16).unwrap_or(255);
        let r = u8::from_str_radix(&s[2..4], 16).unwrap_or(255);
        let g = u8::from_str_radix(&s[4..6], 16).unwrap_or(255);
        let b = u8::from_str_radix(&s[6..8], 16).unwrap_or(255);
        return (r, g, b, a);
    }
    (137, 180, 250, 255)
}
