use image::RgbImage;
use serde::Serialize;

#[derive(Debug, Clone, Copy)]
pub struct Oklab {
    pub l: f64,
    pub a: f64,
    pub b: f64,
}

#[derive(Debug, Clone, Copy)]
pub struct Oklch {
    pub l: f64,
    pub c: f64,
    pub h: f64, // degrees [0, 360)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PaletteScheme {
    Fidelity,
    Vibrant,
    Tonal,
    Expressive,
    Monochrome,
}

impl PaletteScheme {
    pub fn parse(s: &str) -> Self {
        match s.trim().to_ascii_lowercase().as_str() {
            "vibrant" => Self::Vibrant,
            "tonal" => Self::Tonal,
            "expressive" => Self::Expressive,
            "monochrome" | "mono" => Self::Monochrome,
            _ => Self::Fidelity,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Fidelity => "fidelity",
            Self::Vibrant => "vibrant",
            Self::Tonal => "tonal",
            Self::Expressive => "expressive",
            Self::Monochrome => "monochrome",
        }
    }
}

#[derive(Debug, Clone)]
pub struct PaletteOptions {
    pub light_mode: bool,
    pub scheme: PaletteScheme,
    pub seed_rgb: Option<(u8, u8, u8)>,
    pub surface_tint: f64, // 0.0..=1.0
    pub vibrancy: f64,     // 0.5..=1.5
}

impl Default for PaletteOptions {
    fn default() -> Self {
        Self {
            light_mode: false,
            scheme: PaletteScheme::Fidelity,
            seed_rgb: None,
            surface_tint: 0.35,
            vibrancy: 1.0,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct PaletteOutput {
    pub ok: bool,
    pub mode: String,
    pub scheme: String,
    pub background: String,
    pub surface: String,
    #[serde(rename = "surfaceElevated")]
    pub surface_elevated: String,
    pub accent: String,
    #[serde(rename = "secondaryAccent")]
    pub secondary_accent: String,
    pub secondary: String,
    pub tertiary: String,
    #[serde(rename = "onAccent")]
    pub on_accent: String,
    pub text: String,
    #[serde(rename = "secondaryText")]
    pub secondary_text: String,
    pub border: String,
    pub success: String,
    pub warning: String,
    pub error: String,
    #[serde(rename = "dominantBg")]
    pub dominant_bg: String,
    pub candidates: Vec<String>,
    #[serde(rename = "syncedTargets", skip_serializing_if = "Vec::is_empty")]
    pub synced_targets: Vec<String>,
    #[serde(rename = "oscPtys", skip_serializing_if = "Option::is_none")]
    pub osc_ptys: Option<usize>,
}

// ============================================================================
// Pure Rust sRGB <-> Linear RGB <-> OKLab / OKLCH (Bjorn Ottosson's formulas)
// ============================================================================

#[inline]
pub fn srgb_to_linear(c: u8) -> f64 {
    let x = c as f64 / 255.0;
    if x <= 0.04045 {
        x / 12.92
    } else {
        ((x + 0.055) / 1.055).powf(2.4)
    }
}

#[inline]
pub fn linear_to_srgb(x: f64) -> u8 {
    let c = x.clamp(0.0, 1.0);
    let s = if c <= 0.0031308 {
        12.92 * c
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    };
    (s * 255.0).round().clamp(0.0, 255.0) as u8
}

pub fn rgb_to_oklab(r: u8, g: u8, b: u8) -> Oklab {
    let lr = srgb_to_linear(r);
    let lg = srgb_to_linear(g);
    let lb = srgb_to_linear(b);

    let l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb;
    let m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb;
    let s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb;

    let l_ = l.cbrt();
    let m_ = m.cbrt();
    let s_ = s.cbrt();

    Oklab {
        l: 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
        a: 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
        b: 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
    }
}

#[inline]
fn oklab_to_linear_rgb_raw(lab: Oklab) -> (f64, f64, f64) {
    let l_ = lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b;
    let m_ = lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b;
    let s_ = lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b;

    let l = l_ * l_ * l_;
    let m = m_ * m_ * m_;
    let s = s_ * s_ * s_;

    let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
    (r, g, b)
}

#[inline]
fn in_srgb_gamut(r: f64, g: f64, b: f64) -> bool {
    const EPS: f64 = 1e-4;
    let range = -EPS..=1.0 + EPS;
    range.contains(&r) && range.contains(&g) && range.contains(&b)
}

pub fn oklab_to_oklch(lab: Oklab) -> Oklch {
    let c = (lab.a * lab.a + lab.b * lab.b).sqrt();
    let mut h = lab.b.atan2(lab.a).to_degrees();
    if h < 0.0 {
        h += 360.0;
    }
    Oklch { l: lab.l, c, h }
}

pub fn oklch_to_oklab(lch: Oklch) -> Oklab {
    let rad = lch.h.to_radians();
    Oklab {
        l: lch.l,
        a: lch.c * rad.cos(),
        b: lch.c * rad.sin(),
    }
}

/// Converts OKLCH to sRGB with binary-search chroma gamut mapping so hue & lightness
/// remain perceptually faithful even for high-chroma accents.
pub fn oklch_to_rgb(lch: Oklch) -> (u8, u8, u8) {
    let l = lch.l.clamp(0.0, 1.0);
    let c = lch.c.max(0.0);
    let (r0, g0, b0) = oklab_to_linear_rgb_raw(oklch_to_oklab(Oklch { l, c, h: lch.h }));
    if in_srgb_gamut(r0, g0, b0) {
        return (linear_to_srgb(r0), linear_to_srgb(g0), linear_to_srgb(b0));
    }
    let mut lo = 0.0;
    let mut hi = c;
    for _ in 0..14 {
        let mid = 0.5 * (lo + hi);
        let (r, g, b) = oklab_to_linear_rgb_raw(oklch_to_oklab(Oklch { l, c: mid, h: lch.h }));
        if in_srgb_gamut(r, g, b) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    let (r, g, b) = oklab_to_linear_rgb_raw(oklch_to_oklab(Oklch { l, c: lo, h: lch.h }));
    (linear_to_srgb(r), linear_to_srgb(g), linear_to_srgb(b))
}

pub fn oklab_to_rgb(lab: Oklab) -> (u8, u8, u8) {
    oklch_to_rgb(oklab_to_oklch(lab))
}

pub fn rgb_hex(rgb: (u8, u8, u8)) -> String {
    format!("#{:02x}{:02x}{:02x}", rgb.0, rgb.1, rgb.2)
}

pub fn parse_hex_rgb(s: &str) -> Option<(u8, u8, u8)> {
    let clean = s.trim().trim_start_matches('#');
    if clean.len() != 6 {
        return None;
    }
    let r = u8::from_str_radix(&clean[0..2], 16).ok()?;
    let g = u8::from_str_radix(&clean[2..4], 16).ok()?;
    let b = u8::from_str_radix(&clean[4..6], 16).ok()?;
    Some((r, g, b))
}

#[inline]
pub fn hue_diff_deg(a: f64, b: f64) -> f64 {
    let d = (a - b).abs() % 360.0;
    if d > 180.0 { 360.0 - d } else { d }
}

// ============================================================================
// WCAG 2.1 Relative Luminance & Contrast
// ============================================================================

pub fn relative_luminance(rgb: (u8, u8, u8)) -> f64 {
    0.2126 * srgb_to_linear(rgb.0) + 0.7152 * srgb_to_linear(rgb.1) + 0.0722 * srgb_to_linear(rgb.2)
}

pub fn contrast_ratio(a: (u8, u8, u8), b: (u8, u8, u8)) -> f64 {
    let la = relative_luminance(a);
    let lb = relative_luminance(b);
    let (hi, lo) = if la >= lb { (la, lb) } else { (lb, la) };
    (hi + 0.05) / (lo + 0.05)
}

/// Adjusts OKLCH lightness (preserving hue & chroma as much as possible) until
/// contrast against both `bg1` and `bg2` meets `min_ratio`.
pub(crate) fn ensure_contrast_oklch(
    mut lch: Oklch,
    bg1: (u8, u8, u8),
    bg2: (u8, u8, u8),
    min_ratio: f64,
    go_darker: bool,
) -> (u8, u8, u8) {
    let mut best = oklch_to_rgb(lch);
    let mut best_ratio = contrast_ratio(best, bg1).min(contrast_ratio(best, bg2));
    if best_ratio >= min_ratio {
        return best;
    }

    let step = if go_darker { -0.025 } else { 0.025 };
    for _ in 0..42 {
        lch.l = (lch.l + step).clamp(0.02, 0.99);
        let cand = oklch_to_rgb(lch);
        let r = contrast_ratio(cand, bg1).min(contrast_ratio(cand, bg2));
        if r > best_ratio {
            best = cand;
            best_ratio = r;
        }
        if r >= min_ratio {
            return cand;
        }
        if (go_darker && lch.l <= 0.021) || (!go_darker && lch.l >= 0.989) {
            // Desaturate slightly if needed to reach extreme contrast
            lch.c *= 0.7;
            let cand2 = oklch_to_rgb(lch);
            let r2 = contrast_ratio(cand2, bg1).min(contrast_ratio(cand2, bg2));
            if r2 > best_ratio {
                best = cand2;
                best_ratio = r2;
            }
            if r2 >= min_ratio {
                return cand2;
            }
        }
    }
    best
}

pub(crate) fn pick_on_accent(accent: (u8, u8, u8), hue: f64) -> (u8, u8, u8) {
    let dark_ink = ensure_contrast_oklch(
        Oklch { l: 0.14, c: 0.015, h: hue },
        accent,
        accent,
        4.6,
        true,
    );
    let light_ink = ensure_contrast_oklch(
        Oklch { l: 0.97, c: 0.010, h: hue },
        accent,
        accent,
        4.6,
        false,
    );
    if contrast_ratio(dark_ink, accent) >= contrast_ratio(light_ink, accent) {
        dark_ink
    } else {
        light_ink
    }
}

// ============================================================================
// OKLab k-means++ Clustering & Perceptual Candidate Scoring
// ============================================================================

#[inline]
fn lab_dist_sq(a: Oklab, b: Oklab) -> f64 {
    let dl = a.l - b.l;
    let da = a.a - b.a;
    let db = a.b - b.b;
    dl * dl + da * da + db * db
}

#[derive(Debug, Clone)]
pub(crate) struct ClusterCandidate {
    pub(crate) lch: Oklch,
    #[allow(dead_code)]
    pub(crate) population: f64,
    #[allow(dead_code)]
    pub(crate) score: f64,
}

fn luminance_weight(l: f64) -> f64 {
    if l < 0.08 || l > 0.96 {
        return 0.05;
    }
    if l < 0.25 {
        // Keep genuine dark-wallpaper neon/detail accents alive
        return 0.25 + (l - 0.08) / 0.17 * 0.65;
    }
    if l > 0.85 {
        return 0.30 + (0.96 - l) / 0.11 * 0.60;
    }
    // Sweet spot: 0.25..0.85
    1.0 - (l - 0.56).abs() * 0.35
}

pub(crate) fn extract_clusters(img: &RgbImage) -> (Oklab, Vec<ClusterCandidate>) {
    // Subsample evenly to at most ~8192 pixels so k-means++ finishes in < 10 ms
    let total_px = (img.width() as usize) * (img.height() as usize);
    let stride = (total_px / 6400).max(1);

    let mut samples: Vec<Oklab> = Vec::with_capacity((total_px / stride) + 1);
    let mut bg_l = 0.0;
    let mut bg_a = 0.0;
    let mut bg_b = 0.0;
    let mut bg_w = 0.0;

    let mut all_l = 0.0;
    let mut all_a = 0.0;
    let mut all_b = 0.0;
    let mut all_n = 0.0;

    for (idx, p) in img.pixels().enumerate() {
        if idx % stride != 0 {
            continue;
        }
        let lab = rgb_to_oklab(p.0[0], p.0[1], p.0[2]);
        all_l += lab.l;
        all_a += lab.a;
        all_b += lab.b;
        all_n += 1.0;

        // Dominant backdrop leans toward darker/mid regions (L <= 0.62)
        if lab.l <= 0.62 {
            let w = 1.0 - lab.l * 0.5;
            bg_l += lab.l * w;
            bg_a += lab.a * w;
            bg_b += lab.b * w;
            bg_w += w;
        }

        // Filter pure black/white noise out of accent clustering
        if lab.l >= 0.04 && lab.l <= 0.97 {
            samples.push(lab);
        }
    }

    let dominant_bg = if bg_w > 0.0 {
        Oklab { l: bg_l / bg_w, a: bg_a / bg_w, b: bg_b / bg_w }
    } else if all_n > 0.0 {
        Oklab { l: all_l / all_n, a: all_a / all_n, b: all_b / all_n }
    } else {
        Oklab { l: 0.2, a: 0.0, b: -0.02 }
    };

    if samples.is_empty() {
        return (dominant_bg, Vec::new());
    }

    // Deterministic k-means++ initialization (farthest-point + chroma-aware first seed)
    const K: usize = 16;
    let k = K.min(samples.len());
    let mut centers: Vec<Oklab> = Vec::with_capacity(k);

    // First center: highest-chroma mid-luminance sample so small neon accents are always seeded
    let mut first_idx = 0usize;
    let mut first_best = -1.0f64;
    for (i, s) in samples.iter().enumerate() {
        let c = (s.a * s.a + s.b * s.b).sqrt();
        let w = c * luminance_weight(s.l);
        if w > first_best {
            first_best = w;
            first_idx = i;
        }
    }
    centers.push(samples[first_idx]);

    let mut min_dists = vec![f64::MAX; samples.len()];
    for _ in 1..k {
        let last = *centers.last().unwrap();
        let mut far_idx = 0usize;
        let mut far_val = -1.0f64;
        for (i, s) in samples.iter().enumerate() {
            let d = lab_dist_sq(*s, last);
            if d < min_dists[i] {
                min_dists[i] = d;
            }
            // Slight chroma boost ensures distinct vivid accents get their own cluster
            let c = (s.a * s.a + s.b * s.b).sqrt();
            let weighted_d = min_dists[i] * (1.0 + c * 3.0);
            if weighted_d > far_val {
                far_val = weighted_d;
                far_idx = i;
            }
        }
        if far_val <= 1e-9 {
            break;
        }
        centers.push(samples[far_idx]);
    }

    let actual_k = centers.len();
    let mut assign = vec![0usize; samples.len()];

    // Lloyd iterations (12 iterations is plenty for smooth convergence in OKLab)
    for _ in 0..12 {
        let mut sum_l = vec![0.0; actual_k];
        let mut sum_a = vec![0.0; actual_k];
        let mut sum_b = vec![0.0; actual_k];
        let mut count = vec![0usize; actual_k];
        let mut changed = 0usize;

        for (i, s) in samples.iter().enumerate() {
            let mut best_c = 0usize;
            let mut best_d = f64::MAX;
            for (ci, ctr) in centers.iter().enumerate() {
                let d = lab_dist_sq(*s, *ctr);
                if d < best_d {
                    best_d = d;
                    best_c = ci;
                }
            }
            if assign[i] != best_c {
                assign[i] = best_c;
                changed += 1;
            }
            sum_l[best_c] += s.l;
            sum_a[best_c] += s.a;
            sum_b[best_c] += s.b;
            count[best_c] += 1;
        }

        for ci in 0..actual_k {
            if count[ci] > 0 {
                let n = count[ci] as f64;
                centers[ci] = Oklab {
                    l: sum_l[ci] / n,
                    a: sum_a[ci] / n,
                    b: sum_b[ci] / n,
                };
            }
        }

        if changed == 0 {
            break;
        }
    }

    // Score each cluster: population^0.35 * chroma^1.4 * luminance_weight
    let mut counts = vec![0usize; actual_k];
    for &c in &assign {
        counts[c] += 1;
    }
    let total_samples = samples.len() as f64;
    let mut scored: Vec<ClusterCandidate> = Vec::with_capacity(actual_k);
    for ci in 0..actual_k {
        if counts[ci] == 0 {
            continue;
        }
        let pop = counts[ci] as f64 / total_samples;
        let lch = oklab_to_oklch(centers[ci]);
        let lw = luminance_weight(lch.l);
        // Tiny floor on chroma (0.008) so monochromatic images still rank by population & luminance
        let eff_c = lch.c.max(0.008);
        let score = pop.powf(0.35) * eff_c.powf(1.4) * lw;
        scored.push(ClusterCandidate { lch, population: pop, score });
    }

    scored.sort_by(|a, b| b.score.partial_cmp(&a.score).unwrap_or(std::cmp::Ordering::Equal));
    (dominant_bg, scored)
}

pub(crate) fn select_distinct_candidates(scored: &[ClusterCandidate], max_count: usize) -> Vec<ClusterCandidate> {
    let mut selected: Vec<ClusterCandidate> = Vec::with_capacity(max_count);

    // Pass 1: strict distinct hues (>= 22 deg apart) and non-trivial chroma
    for cand in scored {
        if selected.len() >= max_count {
            break;
        }
        if cand.lch.c < 0.022 && cand.population < 0.04 {
            continue;
        }
        let distinct = selected.iter().all(|s| {
            let dh = hue_diff_deg(s.lch.h, cand.lch.h);
            let dl = (s.lch.l - cand.lch.l).abs();
            dh >= 22.0 || (dh >= 12.0 && dl >= 0.22)
        });
        if distinct {
            selected.push(cand.clone());
        }
    }

    // Pass 2: fill up to 6 candidates with relaxed hue separation if wallpaper is low-variety
    if selected.len() < 6 {
        for cand in scored {
            if selected.len() >= 6 {
                break;
            }
            let distinct = selected.iter().all(|s| {
                let dh = hue_diff_deg(s.lch.h, cand.lch.h);
                let dl = (s.lch.l - cand.lch.l).abs();
                let dc = (s.lch.c - cand.lch.c).abs();
                dh >= 12.0 || dl >= 0.14 || dc >= 0.05
            });
            if distinct {
                selected.push(cand.clone());
            }
        }
    }

    selected
}

// ============================================================================
// Full Palette Generation with 5 Schemes & WCAG 2.1 Contrast Guarantees
// ============================================================================

pub fn generate_palette(img: &RgbImage, opts: &PaletteOptions) -> PaletteOutput {
    let (dominant_bg_lab, scored) = extract_clusters(img);
    let dom_lch = oklab_to_oklch(dominant_bg_lab);
    let distinct = select_distinct_candidates(&scored, 8);

    // Format 6..8 clean displayable candidate swatches
    let mut candidate_hexes: Vec<String> = distinct
        .iter()
        .map(|c| {
            let swatch_lch = Oklch {
                l: c.lch.l.clamp(0.42, 0.78),
                c: c.lch.c.clamp(0.03, 0.24),
                h: c.lch.h,
            };
            rgb_hex(oklch_to_rgb(swatch_lch))
        })
        .collect();

    // Ensure at least 6 swatches by deriving harmonious companions if image is nearly solid
    if candidate_hexes.len() < 6 {
        let base_h = distinct.first().map(|c| c.lch.h).unwrap_or(dom_lch.h);
        let base_c = distinct.first().map(|c| c.lch.c).unwrap_or(0.11).clamp(0.04, 0.18);
        let offsets = [30.0, -30.0, 60.0, 150.0, 180.0, 210.0];
        for off in offsets {
            if candidate_hexes.len() >= 6 {
                break;
            }
            let h = (base_h + off + 360.0) % 360.0;
            let hx = rgb_hex(oklch_to_rgb(Oklch { l: 0.64, c: base_c, h }));
            if !candidate_hexes.contains(&hx) {
                candidate_hexes.push(hx);
            }
        }
    }

    // Primary seed color (user override or top scored candidate)
    let primary_lch = if let Some((sr, sg, sb)) = opts.seed_rgb {
        oklab_to_oklch(rgb_to_oklab(sr, sg, sb))
    } else if let Some(first) = distinct.first() {
        first.lch
    } else {
        Oklch { l: 0.65, c: 0.14, h: if dom_lch.c > 0.015 { dom_lch.h } else { 240.0 } }
    };

    let vibrancy = opts.vibrancy.clamp(0.5, 1.5);
    let surface_tint = opts.surface_tint.clamp(0.0, 1.0);

    // Pick secondary & tertiary hues according to scheme
    let pick_other = |min_hue_gap: f64, fallback_shift: f64, skip_hue: Option<f64>| -> Oklch {
        for cand in &distinct {
            if hue_diff_deg(cand.lch.h, primary_lch.h) < min_hue_gap {
                continue;
            }
            if let Some(sh) = skip_hue {
                if hue_diff_deg(cand.lch.h, sh) < 25.0 {
                    continue;
                }
            }
            if cand.lch.c >= 0.035 {
                return cand.lch;
            }
        }
        Oklch {
            l: primary_lch.l,
            c: primary_lch.c * 0.9,
            h: (primary_lch.h + fallback_shift + 360.0) % 360.0,
        }
    };

    let (sec_raw, ter_raw, chroma_mult, tint_mult, bg_hue) = match opts.scheme {
        PaletteScheme::Fidelity => {
            let s = pick_other(30.0, 38.0, None);
            let t = pick_other(50.0, -45.0, Some(s.h));
            // When user explicitly picks a --seed swatch, tint surfaces toward the chosen seed
            let bh = if opts.seed_rgb.is_some() {
                primary_lch.h
            } else if dom_lch.c > 0.015 {
                dom_lch.h
            } else {
                primary_lch.h
            };
            (s, t, 1.05, 1.0, bh)
        }
        PaletteScheme::Vibrant => {
            let s = pick_other(35.0, 48.0, None);
            let t = pick_other(65.0, 120.0, Some(s.h));
            (s, t, 1.28, 1.25, primary_lch.h)
        }
        PaletteScheme::Tonal => {
            let s = pick_other(25.0, 28.0, None);
            let t = pick_other(45.0, -32.0, Some(s.h));
            let bh = if opts.seed_rgb.is_some() {
                primary_lch.h
            } else if dom_lch.c > 0.012 {
                dom_lch.h
            } else {
                primary_lch.h
            };
            (s, t, 0.80, 0.85, bh)
        }
        PaletteScheme::Expressive => {
            let s = pick_other(55.0, 125.0, None);
            let t = pick_other(95.0, 210.0, Some(s.h));
            (s, t, 1.20, 1.10, s.h)
        }
        PaletteScheme::Monochrome => {
            let s = Oklch { l: primary_lch.l, c: 0.016, h: primary_lch.h };
            let t = Oklch { l: primary_lch.l, c: 0.012, h: (primary_lch.h + 180.0) % 360.0 };
            (s, t, 0.16, 0.25, primary_lch.h)
        }
    };

    // Tonal surface ladder in OKLCH
    let surf_c = (0.004 + 0.036 * surface_tint * tint_mult).clamp(0.0, 0.055);
    let accent_c = if opts.scheme == PaletteScheme::Monochrome {
        (0.018 * vibrancy).clamp(0.008, 0.032)
    } else {
        (primary_lch.c.clamp(0.09, 0.22) * chroma_mult * vibrancy).clamp(0.06, 0.27)
    };
    let sec_c = if opts.scheme == PaletteScheme::Monochrome {
        (0.014 * vibrancy).clamp(0.006, 0.026)
    } else {
        (sec_raw.c.clamp(0.08, 0.20) * chroma_mult * vibrancy).clamp(0.05, 0.25)
    };
    let ter_c = if opts.scheme == PaletteScheme::Monochrome {
        (0.012 * vibrancy).clamp(0.005, 0.022)
    } else {
        (ter_raw.c.clamp(0.08, 0.19) * chroma_mult * vibrancy).clamp(0.05, 0.24)
    };

    let (bg, surf, surf_el, border, text, text_sub, accent, accent2, tertiary, success, warning, error) =
        if opts.light_mode {
            let bg = oklch_to_rgb(Oklch { l: 0.968, c: surf_c * 0.45, h: bg_hue });
            let surf = oklch_to_rgb(Oklch { l: 0.928, c: surf_c * 0.65, h: bg_hue });
            let surf_el = oklch_to_rgb(Oklch { l: 0.885, c: surf_c * 0.80, h: bg_hue });
            let border = oklch_to_rgb(Oklch { l: 0.775, c: surf_c * 0.95, h: bg_hue });

            let text = ensure_contrast_oklch(Oklch { l: 0.20, c: surf_c * 0.4, h: bg_hue }, bg, surf, 8.5, true);
            let text_sub = ensure_contrast_oklch(Oklch { l: 0.42, c: surf_c * 0.5, h: bg_hue }, bg, surf, 4.8, true);

            let accent = ensure_contrast_oklch(Oklch { l: 0.52, c: accent_c, h: primary_lch.h }, bg, surf, 4.6, true);
            let accent2 = ensure_contrast_oklch(Oklch { l: 0.53, c: sec_c, h: sec_raw.h }, bg, surf, 4.5, true);
            let tertiary = ensure_contrast_oklch(Oklch { l: 0.54, c: ter_c, h: ter_raw.h }, bg, surf, 4.5, true);

            let success = ensure_contrast_oklch(Oklch { l: 0.52, c: 0.14, h: 148.0 }, bg, surf, 4.5, true);
            let warning = ensure_contrast_oklch(Oklch { l: 0.56, c: 0.14, h: 72.0 }, bg, surf, 4.5, true);
            let error = ensure_contrast_oklch(Oklch { l: 0.52, c: 0.18, h: 22.0 }, bg, surf, 4.5, true);
            (bg, surf, surf_el, border, text, text_sub, accent, accent2, tertiary, success, warning, error)
        } else {
            let bg = oklch_to_rgb(Oklch { l: 0.148, c: surf_c * 0.85, h: bg_hue });
            let surf = oklch_to_rgb(Oklch { l: 0.208, c: surf_c, h: bg_hue });
            let surf_el = oklch_to_rgb(Oklch { l: 0.268, c: surf_c * 1.1, h: bg_hue });
            let border = oklch_to_rgb(Oklch { l: 0.365, c: surf_c * 1.15, h: bg_hue });

            let text = ensure_contrast_oklch(Oklch { l: 0.935, c: surf_c * 0.35, h: bg_hue }, bg, surf, 8.5, false);
            let text_sub = ensure_contrast_oklch(Oklch { l: 0.745, c: surf_c * 0.55, h: bg_hue }, bg, surf, 4.8, false);

            let accent = ensure_contrast_oklch(Oklch { l: 0.74, c: accent_c, h: primary_lch.h }, bg, surf, 4.6, false);
            let accent2 = ensure_contrast_oklch(Oklch { l: 0.75, c: sec_c, h: sec_raw.h }, bg, surf, 4.5, false);
            let tertiary = ensure_contrast_oklch(Oklch { l: 0.74, c: ter_c, h: ter_raw.h }, bg, surf, 4.5, false);

            let success = ensure_contrast_oklch(Oklch { l: 0.77, c: 0.14, h: 148.0 }, bg, surf, 4.5, false);
            let warning = ensure_contrast_oklch(Oklch { l: 0.82, c: 0.14, h: 82.0 }, bg, surf, 4.5, false);
            let error = ensure_contrast_oklch(Oklch { l: 0.72, c: 0.17, h: 20.0 }, bg, surf, 4.5, false);
            (bg, surf, surf_el, border, text, text_sub, accent, accent2, tertiary, success, warning, error)
        };

    let on_accent = pick_on_accent(accent, primary_lch.h);
    let sec_hex = rgb_hex(accent2);

    PaletteOutput {
        ok: true,
        mode: if opts.light_mode { "light".to_string() } else { "dark".to_string() },
        scheme: opts.scheme.as_str().to_string(),
        background: rgb_hex(bg),
        surface: rgb_hex(surf),
        surface_elevated: rgb_hex(surf_el),
        accent: rgb_hex(accent),
        secondary_accent: sec_hex.clone(),
        secondary: sec_hex,
        tertiary: rgb_hex(tertiary),
        on_accent: rgb_hex(on_accent),
        text: rgb_hex(text),
        secondary_text: rgb_hex(text_sub),
        border: rgb_hex(border),
        success: rgb_hex(success),
        warning: rgb_hex(warning),
        error: rgb_hex(error),
        dominant_bg: rgb_hex(oklab_to_rgb(dominant_bg_lab)),
        candidates: candidate_hexes,
        synced_targets: Vec::new(),
        osc_ptys: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgb;

    #[test]
    fn oklab_oklch_roundtrip() {
        let samples = [
            (0, 0, 0),
            (255, 255, 255),
            (220, 48, 88),
            (46, 196, 182),
            (116, 199, 236),
            (30, 30, 46),
            (249, 226, 175),
        ];
        for (r, g, b) in samples {
            let lab = rgb_to_oklab(r, g, b);
            let lch = oklab_to_oklch(lab);
            let lab2 = oklch_to_oklab(lch);
            let (r2, g2, b2) = oklab_to_rgb(lab2);
            assert!((r as i16 - r2 as i16).abs() <= 1, "R mismatch for ({r},{g},{b}) -> ({r2},{g2},{b2})");
            assert!((g as i16 - g2 as i16).abs() <= 1, "G mismatch for ({r},{g},{b}) -> ({r2},{g2},{b2})");
            assert!((b as i16 - b2 as i16).abs() <= 1, "B mismatch for ({r},{g},{b}) -> ({r2},{g2},{b2})");
        }
    }

    #[test]
    fn wcag_contrast_guarantees() {
        let mut img = RgbImage::from_pixel(128, 128, Rgb([22, 26, 36]));
        for y in 40..70 {
            for x in 40..70 {
                img.put_pixel(x, y, Rgb([65, 180, 245]));
            }
        }
        let schemes = [
            PaletteScheme::Fidelity,
            PaletteScheme::Vibrant,
            PaletteScheme::Tonal,
            PaletteScheme::Expressive,
            PaletteScheme::Monochrome,
        ];
        for light in [false, true] {
            for scheme in schemes {
                let pal = generate_palette(&img, &PaletteOptions {
                    light_mode: light,
                    scheme,
                    seed_rgb: None,
                    surface_tint: 0.4,
                    vibrancy: 1.1,
                });
                let bg = parse_hex_rgb(&pal.background).unwrap();
                let surf = parse_hex_rgb(&pal.surface).unwrap();
                let txt = parse_hex_rgb(&pal.text).unwrap();
                let acc = parse_hex_rgb(&pal.accent).unwrap();
                let on_acc = parse_hex_rgb(&pal.on_accent).unwrap();

                assert!(contrast_ratio(txt, bg) >= 7.0, "text/bg contrast failed for {:?} light={light}", scheme);
                assert!(contrast_ratio(txt, surf) >= 7.0, "text/surf contrast failed for {:?} light={light}", scheme);
                assert!(contrast_ratio(acc, surf) >= 4.5, "accent/surf contrast failed for {:?} light={light}", scheme);
                assert!(contrast_ratio(on_acc, acc) >= 4.5, "onAccent/accent contrast failed for {:?} light={light}", scheme);
                assert!(pal.candidates.len() >= 6, "expected >= 6 candidates");
            }
        }
    }

    #[test]
    fn extracts_small_vibrant_accent_on_dark_bg() {
        // 98% dark charcoal background + 2% bright neon magenta/cyan accent
        let mut img = RgbImage::from_pixel(160, 160, Rgb([18, 20, 24]));
        // 22x22 = 484 pixels out of 25600 (~1.9%)
        for y in 60..82 {
            for x in 60..82 {
                img.put_pixel(x, y, Rgb([255, 45, 165]));
            }
        }
        let pal = generate_palette(&img, &PaletteOptions::default());
        let acc = parse_hex_rgb(&pal.accent).unwrap();
        let acc_lch = oklab_to_oklch(rgb_to_oklab(acc.0, acc.1, acc.2));
        let target_lch = oklab_to_oklch(rgb_to_oklab(255, 45, 165));
        assert!(
            hue_diff_deg(acc_lch.h, target_lch.h) < 25.0,
            "Expected neon magenta hue (~{:.1} deg), got {:.1} deg (accent={})",
            target_lch.h, acc_lch.h, pal.accent
        );
    }
}
