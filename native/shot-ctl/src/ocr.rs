use image::codecs::png::{CompressionType, FilterType, PngEncoder};
use image::{ColorType, ImageEncoder};
use serde::Serialize;
use std::io::Write;
use std::process::{Command, Stdio};

pub const INSTALL_HINT: &str = "sudo pacman -S tesseract tesseract-data-ukr tesseract-data-eng";

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OcrResult {
    pub ok: bool,
    pub text: String,
    pub lang: String,
    pub chars: usize,
    pub missing: String,
    pub error: String,
    pub install_hint: String,
}

impl OcrResult {
    fn err_missing(missing: &str, error: impl Into<String>) -> Self {
        Self {
            ok: false,
            text: String::new(),
            lang: String::new(),
            chars: 0,
            missing: missing.to_string(),
            error: error.into(),
            install_hint: INSTALL_HINT.to_string(),
        }
    }

    fn err(error: impl Into<String>) -> Self {
        Self {
            ok: false,
            text: String::new(),
            lang: String::new(),
            chars: 0,
            missing: String::new(),
            error: error.into(),
            install_hint: String::new(),
        }
    }
}

/// Select the best available language combination from `tesseract --list-langs` output.
pub fn select_ocr_lang(list_langs_stdout: &str) -> Option<String> {
    let mut has_ukr = false;
    let mut has_eng = false;
    for line in list_langs_stdout.lines().skip(1) {
        let lang = line.trim();
        if lang == "ukr" {
            has_ukr = true;
        } else if lang == "eng" {
            has_eng = true;
        }
    }
    match (has_ukr, has_eng) {
        (true, true) => Some("ukr+eng".to_string()),
        (true, false) => Some("ukr".to_string()),
        (false, true) => Some("eng".to_string()),
        (false, false) => None,
    }
}

/// Trim noise and collapse excessive blank lines from OCR output.
pub fn clean_ocr_text(raw: &str) -> String {
    let normalized = raw.replace("\r\n", "\n").replace('\r', "\n");
    let mut out = String::with_capacity(normalized.len());
    let mut blank_run = 0usize;
    for line in normalized.lines() {
        let trimmed_end = line.trim_end();
        if trimmed_end.is_empty() {
            blank_run += 1;
            if blank_run <= 1 && !out.is_empty() {
                out.push('\n');
            }
        } else {
            blank_run = 0;
            if !out.is_empty() {
                out.push('\n');
            }
            out.push_str(trimmed_end);
        }
    }
    out.trim().to_string()
}

pub fn detect_tesseract_lang() -> Result<String, Box<OcrResult>> {
    let output = match Command::new("tesseract").arg("--list-langs").output() {
        Ok(o) => o,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            return Err(Box::new(OcrResult::err_missing(
                "tesseract",
                "tesseract is not installed",
            )));
        }
        Err(e) => {
            return Err(Box::new(OcrResult::err(format!("failed to run tesseract: {e}"))));
        }
    };

    let combined = format!(
        "{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    match select_ocr_lang(&combined) {
        Some(lang) => Ok(lang),
        None => Err(Box::new(OcrResult::err_missing(
            "lang",
            "tesseract language data (ukr/eng) not installed",
        ))),
    }
}

pub fn ocr_png_bytes(png_bytes: &[u8]) -> OcrResult {
    let lang = match detect_tesseract_lang() {
        Ok(l) => l,
        Err(res) => return *res,
    };

    let mut child = match Command::new("tesseract")
        .args(["stdin", "stdout", "-l", &lang, "--psm", "6"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            return OcrResult::err_missing("tesseract", "tesseract is not installed");
        }
        Err(e) => return OcrResult::err(format!("spawn tesseract: {e}")),
    };

    if let Some(mut stdin) = child.stdin.take() {
        if let Err(e) = stdin.write_all(png_bytes) {
            return OcrResult::err(format!("write PNG to tesseract: {e}"));
        }
    }

    let output = match child.wait_with_output() {
        Ok(o) => o,
        Err(e) => return OcrResult::err(format!("wait tesseract: {e}")),
    };

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
        return OcrResult::err(if stderr.is_empty() {
            format!("tesseract exited with {}", output.status)
        } else {
            stderr
        });
    }

    let cleaned = clean_ocr_text(&String::from_utf8_lossy(&output.stdout));
    let chars = cleaned.chars().count();
    OcrResult {
        ok: true,
        text: cleaned,
        lang,
        chars,
        missing: String::new(),
        error: String::new(),
        install_hint: String::new(),
    }
}

pub fn ocr_rgba_region(
    rgba: &[u8],
    img_w: u32,
    img_h: u32,
    rx: u32,
    ry: u32,
    rw: u32,
    rh: u32,
) -> OcrResult {
    if img_w == 0 || img_h == 0 || rw < 2 || rh < 2 {
        return OcrResult::err("selected region is too small for OCR");
    }
    let x0 = rx.min(img_w.saturating_sub(1));
    let y0 = ry.min(img_h.saturating_sub(1));
    let cw = rw.min(img_w.saturating_sub(x0));
    let ch = rh.min(img_h.saturating_sub(y0));
    if cw < 2 || ch < 2 {
        return OcrResult::err("selected region is empty");
    }

    let mut cropped = vec![0u8; (cw as usize) * (ch as usize) * 4];
    for row in 0..ch {
        let src_off = (((y0 + row) as usize) * (img_w as usize) + (x0 as usize)) * 4;
        let dst_off = (row as usize) * (cw as usize) * 4;
        let len = (cw as usize) * 4;
        if src_off + len <= rgba.len() && dst_off + len <= cropped.len() {
            cropped[dst_off..dst_off + len].copy_from_slice(&rgba[src_off..src_off + len]);
        }
    }

    let mut png_bytes = Vec::with_capacity((cw as usize) * (ch as usize));
    let enc = PngEncoder::new_with_quality(&mut png_bytes, CompressionType::Fast, FilterType::NoFilter);
    if let Err(e) = enc.write_image(&cropped, cw, ch, ColorType::Rgba8.into()) {
        return OcrResult::err(format!("encode PNG for OCR: {e}"));
    }

    ocr_png_bytes(&png_bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn selects_best_available_lang() {
        assert_eq!(
            select_ocr_lang("List of available languages (3):\neng\nosd\nukr\n"),
            Some("ukr+eng".to_string())
        );
        assert_eq!(
            select_ocr_lang("List of available languages (2):\neng\nosd\n"),
            Some("eng".to_string())
        );
        assert_eq!(
            select_ocr_lang("List of available languages (2):\nafr\nosd\n"),
            None
        );
    }

    #[test]
    fn cleans_ocr_whitespace() {
        assert_eq!(
            clean_ocr_text("\n\n  Hello world  \r\n\r\n\r\nПривіт   \n\n"),
            "Hello world\n\nПривіт"
        );
    }
}
