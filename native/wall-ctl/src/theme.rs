use crate::palette::{
    self, contrast_ratio, oklab_to_oklch, oklch_to_rgb, parse_hex_rgb, rgb_to_oklab,
    Oklch, PaletteOutput,
};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

const TMPL_HYPR_LUA: &str = include_str!("../templates/hyprland-colors.lua.tmpl");
const TMPL_GTK_CSS: &str = include_str!("../templates/gtk-colors.css.tmpl");
const TMPL_QT_CONF: &str = include_str!("../templates/qt-colors.conf.tmpl");
const TMPL_KDE_COLORS: &str = include_str!("../templates/kde-colors.colors.tmpl");
const TMPL_KITTY: &str = include_str!("../templates/kitty-colors.conf.tmpl");
const TMPL_FOOT: &str = include_str!("../templates/foot-colors.ini.tmpl");
const TMPL_ALACRITTY: &str = include_str!("../templates/alacritty-colors.toml.tmpl");
const TMPL_GHOSTTY: &str = include_str!("../templates/ghostty-theme.tmpl");
const TMPL_NVIM_LUA: &str = include_str!("../templates/nvim-colors.lua.tmpl");
const TMPL_PALETTE_CSS: &str = include_str!("../templates/palette.css.tmpl");

const GTK_IMPORT_MARKER: &str = "/* QuickShellUA */";
const GTK_IMPORT_LINE: &str = "@import url(\"quickshellua.css\"); /* QuickShellUA */";
const LEGACY_TERM_MARKER: &str = "# QuickShellUA";
const BLOCK_BEGIN: &str = "# BEGIN QuickShellUA";
const BLOCK_END: &str = "# END QuickShellUA";
const KITTY_DIRECTIVE: &str = "include quickshellua-colors.conf";
const FOOT_DIRECTIVE: &str = "include=~/.config/foot/quickshellua-colors.ini";
const ALACRITTY_DIRECTIVE: &str = "general.import = [\"~/.config/alacritty/quickshellua-colors.toml\"]";
const GHOSTTY_DIRECTIVE: &str = "theme = quickshellua";

#[derive(Debug, Clone, Deserialize)]
pub struct SavedPalette {
    #[serde(default = "default_mode")]
    pub mode: String,
    #[serde(default = "default_scheme")]
    pub scheme: String,
    pub background: String,
    pub surface: String,
    #[serde(rename = "surfaceElevated", default)]
    pub surface_elevated: String,
    pub accent: String,
    #[serde(rename = "secondaryAccent", default)]
    pub secondary_accent: String,
    #[serde(default)]
    pub secondary: String,
    #[serde(default)]
    pub tertiary: String,
    #[serde(rename = "onAccent", default)]
    pub on_accent: String,
    pub text: String,
    #[serde(rename = "secondaryText", default)]
    pub secondary_text: String,
    pub border: String,
    #[serde(default = "default_success")]
    pub success: String,
    #[serde(default = "default_warning")]
    pub warning: String,
    #[serde(default = "default_error")]
    pub error: String,
}

fn default_mode() -> String { "dark".to_string() }
fn default_scheme() -> String { "fidelity".to_string() }
fn default_success() -> String { "#81daa1".to_string() }
fn default_warning() -> String { "#efca80".to_string() }
fn default_error() -> String { "#eb6f84".to_string() }

impl From<&PaletteOutput> for SavedPalette {
    fn from(p: &PaletteOutput) -> Self {
        Self {
            mode: p.mode.clone(),
            scheme: p.scheme.clone(),
            background: p.background.clone(),
            surface: p.surface.clone(),
            surface_elevated: p.surface_elevated.clone(),
            accent: p.accent.clone(),
            secondary_accent: p.secondary_accent.clone(),
            secondary: p.secondary.clone(),
            tertiary: p.tertiary.clone(),
            on_accent: p.on_accent.clone(),
            text: p.text.clone(),
            secondary_text: p.secondary_text.clone(),
            border: p.border.clone(),
            success: p.success.clone(),
            warning: p.warning.clone(),
            error: p.error.clone(),
        }
    }
}

#[derive(Debug, Deserialize)]
struct CustomTemplateEntry {
    template: String,
    output: String,
}

#[derive(Debug, Serialize)]
pub struct ApplyReport {
    pub ok: bool,
    pub applied: Vec<String>,
    pub skipped: Vec<String>,
    pub files: Vec<String>,
    #[serde(rename = "oscPtys")]
    pub osc_ptys: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

#[derive(Debug, Serialize)]
struct TargetStatus {
    available: bool,
    configured: bool,
    detail: String,
}

#[derive(Debug, Serialize)]
struct StatusReport {
    ok: bool,
    #[serde(rename = "paletteExists")]
    palette_exists: bool,
    #[serde(rename = "palettePath")]
    palette_path: String,
    targets: HashMap<String, TargetStatus>,
}

#[derive(Debug, Serialize)]
struct ResetReport {
    ok: bool,
    reset: Vec<String>,
}

// ============================================================================
// Path & Atomic Write Helpers
// ============================================================================

fn home_dir() -> PathBuf {
    env::var("HOME").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from("/"))
}

fn config_home() -> PathBuf {
    env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"))
}

fn cache_theme_dir() -> PathBuf {
    env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"))
        .join("quickshell-theme")
}

fn data_home() -> PathBuf {
    env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"))
}

fn expand_path(raw: &str) -> PathBuf {
    let s = raw.trim();
    if s == "~" {
        return home_dir();
    }
    if let Some(rest) = s.strip_prefix("~/") {
        return home_dir().join(rest);
    }
    PathBuf::from(s)
}

fn which_exists(bin: &str) -> bool {
    if let Ok(path_var) = env::var("PATH") {
        for dir in path_var.split(':') {
            let cand = Path::new(dir).join(bin);
            if cand.is_file() {
                return true;
            }
        }
    }
    false
}

pub fn atomic_write(path: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
    }
    let fname = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file");
    let tmp = path.with_file_name(format!(".{fname}.qsua.tmp.{}", std::process::id()));
    {
        let mut f = fs::File::create(&tmp).map_err(|e| format!("create {}: {e}", tmp.display()))?;
        f.write_all(content.as_bytes())
            .map_err(|e| format!("write {}: {e}", tmp.display()))?;
        let _ = f.sync_all();
    }
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("rename {} -> {}: {e}", tmp.display(), path.display())
    })
}

// ============================================================================
// OKLCH Harmonized 16 ANSI Colors (WCAG >= 4.5 on bg)
// ============================================================================

fn shortest_hue_lerp(from_h: f64, to_h: f64, factor: f64) -> f64 {
    let mut diff = (to_h - from_h) % 360.0;
    if diff > 180.0 {
        diff -= 360.0;
    } else if diff < -180.0 {
        diff += 360.0;
    }
    (from_h + diff * factor + 360.0) % 360.0
}

fn ensure_ansi_wcag(mut lch: Oklch, bg: (u8, u8, u8), min_ratio: f64, light_bg: bool) -> (u8, u8, u8) {
    let mut best = oklch_to_rgb(lch);
    let mut best_r = contrast_ratio(best, bg);
    if best_r >= min_ratio {
        return best;
    }
    let step = if light_bg { -0.025 } else { 0.025 };
    for _ in 0..42 {
        lch.l = (lch.l + step).clamp(0.03, 0.98);
        let cand = oklch_to_rgb(lch);
        let r = contrast_ratio(cand, bg);
        if r > best_r {
            best = cand;
            best_r = r;
        }
        if r >= min_ratio {
            return cand;
        }
        if (light_bg && lch.l <= 0.035) || (!light_bg && lch.l >= 0.975) {
            lch.c *= 0.72;
        }
    }
    best
}

pub fn generate_ansi16(pal: &SavedPalette) -> [(u8, u8, u8); 16] {
    let bg = parse_hex_rgb(&pal.background).unwrap_or((18, 20, 26));
    let brd = parse_hex_rgb(&pal.border).unwrap_or((80, 84, 96));
    let txt = parse_hex_rgb(&pal.text).unwrap_or((235, 238, 244));
    let sub = parse_hex_rgb(&pal.secondary_text).unwrap_or((178, 184, 196));
    let acc = parse_hex_rgb(&pal.accent).unwrap_or((116, 199, 236));
    let acc_h = oklab_to_oklch(rgb_to_oklab(acc.0, acc.1, acc.2)).h;
    let light_bg = pal.mode == "light" || palette::relative_luminance(bg) > 0.45;

    // Canonical hues: Red, Green, Yellow, Blue, Magenta, Cyan
    let base_hues: [f64; 6] = [24.0, 145.0, 86.0, 252.0, 322.0, 198.0];
    let norm_l = if light_bg { 0.48 } else { 0.73 };
    let bright_l = if light_bg { 0.40 } else { 0.81 };
    let norm_c = 0.145;
    let bright_c = 0.175;

    let mut out = [(0u8, 0u8, 0u8); 16];
    out[0] = bg;
    out[8] = ensure_ansi_wcag(oklab_to_oklch(rgb_to_oklab(brd.0, brd.1, brd.2)), bg, 3.0, light_bg);
    out[7] = ensure_ansi_wcag(oklab_to_oklch(rgb_to_oklab(sub.0, sub.1, sub.2)), bg, 4.6, light_bg);
    out[15] = ensure_ansi_wcag(oklab_to_oklch(rgb_to_oklab(txt.0, txt.1, txt.2)), bg, 7.0, light_bg);

    for i in 0..6 {
        // Gentle 16% OKLCH hue harmonization toward wallpaper accent
        let h = shortest_hue_lerp(base_hues[i], acc_h, 0.16);
        out[1 + i] = ensure_ansi_wcag(Oklch { l: norm_l, c: norm_c, h }, bg, 4.6, light_bg);
        out[9 + i] = ensure_ansi_wcag(Oklch { l: bright_l, c: bright_c, h }, bg, 4.6, light_bg);
    }

    out
}

pub fn build_token_map(pal: &SavedPalette) -> HashMap<String, (u8, u8, u8)> {
    let bg = parse_hex_rgb(&pal.background).unwrap_or((18, 20, 26));
    let surf = parse_hex_rgb(&pal.surface).unwrap_or((28, 31, 40));
    let surf_el = parse_hex_rgb(&pal.surface_elevated).unwrap_or(surf);
    let brd = parse_hex_rgb(&pal.border).unwrap_or((70, 74, 88));
    let txt = parse_hex_rgb(&pal.text).unwrap_or((235, 238, 244));
    let sub = parse_hex_rgb(&pal.secondary_text).unwrap_or((175, 180, 192));
    let acc = parse_hex_rgb(&pal.accent).unwrap_or((116, 199, 236));
    let on_acc = parse_hex_rgb(&pal.on_accent).unwrap_or(bg);
    let sec_hex = if !pal.secondary.is_empty() { &pal.secondary } else { &pal.secondary_accent };
    let sec = parse_hex_rgb(sec_hex).unwrap_or(acc);
    let ter = parse_hex_rgb(&pal.tertiary).unwrap_or(sec);
    let err = parse_hex_rgb(&pal.error).unwrap_or((235, 111, 132));
    let warn = parse_hex_rgb(&pal.warning).unwrap_or((239, 202, 128));
    let ok = parse_hex_rgb(&pal.success).unwrap_or((129, 218, 161));

    let mut m = HashMap::with_capacity(32);
    m.insert("bg".to_string(), bg);
    m.insert("surface".to_string(), surf);
    m.insert("surface_elevated".to_string(), surf_el);
    m.insert("border".to_string(), brd);
    m.insert("text".to_string(), txt);
    m.insert("text_muted".to_string(), sub);
    m.insert("accent".to_string(), acc);
    m.insert("on_accent".to_string(), on_acc);
    m.insert("secondary".to_string(), sec);
    m.insert("tertiary".to_string(), ter);
    m.insert("error".to_string(), err);
    m.insert("warning".to_string(), warn);
    m.insert("success".to_string(), ok);

    let ansi = generate_ansi16(pal);
    for (idx, rgb) in ansi.iter().enumerate() {
        m.insert(format!("ansi{idx}"), *rgb);
    }
    m
}

// ============================================================================
// Pure Rust Placeholder Renderer
// Supports: {{token.hex}}, {{token.hex_stripped}}, {{token.rgb}},
//           {{token.rgba(0.85)}}, {{token.hypr}}, {{token.hypr(ee)}}
// ============================================================================

fn format_token(rgb: (u8, u8, u8), fmt: &str) -> Option<String> {
    let (r, g, b) = rgb;
    if fmt == "hex" {
        return Some(format!("#{r:02x}{g:02x}{b:02x}"));
    }
    if fmt == "hex_stripped" {
        return Some(format!("{r:02x}{g:02x}{b:02x}"));
    }
    if fmt == "rgb" {
        return Some(format!("{r}, {g}, {b}"));
    }
    if fmt == "hypr" {
        return Some(format!("rgba({r:02x}{g:02x}{b:02x}ff)"));
    }
    if let Some(inner) = fmt.strip_prefix("hypr(").and_then(|s| s.strip_suffix(')')) {
        let a = inner.trim();
        let alpha_hex = if a.len() == 2 && a.chars().all(|c| c.is_ascii_hexdigit()) {
            a.to_ascii_lowercase()
        } else if let Ok(f) = a.parse::<f64>() {
            let byte = (f.clamp(0.0, 1.0) * 255.0).round() as u8;
            format!("{byte:02x}")
        } else {
            "ff".to_string()
        };
        return Some(format!("rgba({r:02x}{g:02x}{b:02x}{alpha_hex})"));
    }
    if let Some(inner) = fmt.strip_prefix("rgba(").and_then(|s| s.strip_suffix(')')) {
        let a = inner.trim();
        if let Ok(f) = a.parse::<f64>() {
            let clamped = f.clamp(0.0, 1.0);
            return Some(format!("rgba({r}, {g}, {b}, {clamped})"));
        }
    }
    None
}

pub fn render_template(tmpl: &str, tokens: &HashMap<String, (u8, u8, u8)>) -> String {
    let mut out = String::with_capacity(tmpl.len() + 64);
    let mut rest = tmpl;
    while let Some(start) = rest.find("{{") {
        out.push_str(&rest[..start]);
        let after_open = &rest[start + 2..];
        if let Some(end) = after_open.find("}}") {
            let expr = after_open[..end].trim();
            if let Some((tok_name, fmt)) = expr.split_once('.') {
                if let Some(&rgb) = tokens.get(tok_name.trim()) {
                    if let Some(rendered) = format_token(rgb, fmt.trim()) {
                        out.push_str(&rendered);
                        rest = &after_open[end + 2..];
                        continue;
                    }
                }
            }
            // Unknown placeholder: preserve verbatim
            out.push_str("{{");
            out.push_str(&after_open[..end]);
            out.push_str("}}");
            rest = &after_open[end + 2..];
        } else {
            out.push_str("{{");
            rest = after_open;
            break;
        }
    }
    out.push_str(rest);
    out
}

// ============================================================================
// Non-destructive GTK @import Management & Qt/Hyprland/Terminal Sync
// ============================================================================

pub fn ensure_gtk_import_in_file(gtk_css: &Path) -> Result<bool, String> {
    let existing = fs::read_to_string(gtk_css).unwrap_or_default();
    if existing.lines().any(|l| l.contains(GTK_IMPORT_MARKER) || l.contains("quickshellua.css")) {
        return Ok(false);
    }
    if gtk_css.is_file() {
        let bak = gtk_css.with_file_name("gtk.css.quickshellua.bak");
        if !bak.exists() {
            let _ = fs::copy(gtk_css, &bak);
        }
    }
    let mut next = String::with_capacity(existing.len() + GTK_IMPORT_LINE.len() + 2);
    next.push_str(GTK_IMPORT_LINE);
    next.push('\n');
    if !existing.is_empty() {
        next.push_str(&existing);
    }
    atomic_write(gtk_css, &next)?;
    Ok(true)
}

pub fn remove_gtk_import_from_file(gtk_css: &Path) -> Result<bool, String> {
    if !gtk_css.is_file() {
        return Ok(false);
    }
    let existing = fs::read_to_string(gtk_css).map_err(|e| format!("read {}: {e}", gtk_css.display()))?;
    let mut changed = false;
    let kept: Vec<&str> = existing
        .lines()
        .filter(|l| {
            let is_ours = l.contains(GTK_IMPORT_MARKER)
                || l.contains("quickshellua.css")
                || l.contains("quickshell-theme/gtk-colors.css");
            if is_ours {
                changed = true;
            }
            !is_ours
        })
        .collect();
    if !changed {
        return Ok(false);
    }
    let mut next = kept.join("\n");
    if !next.is_empty() {
        next.push('\n');
    }
    atomic_write(gtk_css, &next)?;
    Ok(true)
}

fn update_qtct_conf(conf_path: &Path, scheme_path: &Path) {
    if !conf_path.is_file() {
        return;
    }
    let Ok(existing) = fs::read_to_string(conf_path) else { return };
    let scheme_str = scheme_path.to_string_lossy();
    let mut saw_path = false;
    let mut saw_custom = false;
    let mut in_appearance = false;
    let mut out_lines: Vec<String> = Vec::new();

    for line in existing.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            if in_appearance {
                if !saw_custom {
                    out_lines.push("custom_palette=true".to_string());
                    saw_custom = true;
                }
                if !saw_path {
                    out_lines.push(format!("color_scheme_path={scheme_str}"));
                    saw_path = true;
                }
            }
            in_appearance = trimmed.eq_ignore_ascii_case("[Appearance]");
            out_lines.push(line.to_string());
            continue;
        }
        if in_appearance && trimmed.starts_with("color_scheme_path=") {
            out_lines.push(format!("color_scheme_path={scheme_str}"));
            saw_path = true;
            continue;
        }
        if in_appearance && trimmed.starts_with("custom_palette=") {
            out_lines.push("custom_palette=true".to_string());
            saw_custom = true;
            continue;
        }
        out_lines.push(line.to_string());
    }
    if in_appearance {
        if !saw_custom {
            out_lines.push("custom_palette=true".to_string());
        }
        if !saw_path {
            out_lines.push(format!("color_scheme_path={scheme_str}"));
        }
    }
    let mut next = out_lines.join("\n");
    next.push('\n');
    let _ = atomic_write(conf_path, &next);
}

fn hypr_apply_borders(active: &str, secondary: &str, inactive: &str, shadow: &str) -> bool {
    if !hypr_ipc::is_available() {
        return false;
    }
    // Hyprland 0.57+ (Lua): live update via direct socket `eval` without full reload
    let lua_code = format!(
        "hl.config({{ general = {{ col = {{ active_border = \"{active}\", inactive_border = \"{inactive}\" }} }}, decoration = {{ shadow = {{ color = \"{shadow}\" }} }} }})"
    );
    if let Ok(resp) = hypr_ipc::eval(&lua_code) {
        if hypr_ipc::is_ok_response(&resp) {
            return true;
        }
    }
    // Legacy Hyprland <= 0.56 fallback: direct socket `[[BATCH]]`
    let cmds = vec![
        format!("keyword general:col.active_border {active} {secondary} 45deg"),
        format!("keyword general:col.inactive_border {inactive}"),
        format!("keyword decoration:shadow:color {shadow}"),
    ];
    hypr_ipc::batch(&cmds)
        .map(|r| hypr_ipc::is_ok_response(&r))
        .unwrap_or(false)
}

fn process_matches_uid(proc_dir: &Path, my_euid: u32) -> bool {
    let Ok(status) = fs::read_to_string(proc_dir.join("status")) else {
        return false;
    };
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            let mut parts = rest.split_whitespace();
            let real_uid = parts.next().and_then(|s| s.parse::<u32>().ok());
            let eff_uid = parts.next().and_then(|s| s.parse::<u32>().ok());
            return eff_uid == Some(my_euid) || real_uid == Some(my_euid);
        }
    }
    false
}

fn signal_processes_by_comm(target_comm: &str, sig: i32) -> bool {
    let Ok(entries) = fs::read_dir("/proc") else { return false };
    let my_euid = unsafe { libc::geteuid() };
    let mut sent = false;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(pid_str) = name.to_str() else { continue };
        let Ok(pid) = pid_str.parse::<i32>() else { continue };
        let proc_dir = entry.path();
        if let Ok(comm) = fs::read_to_string(proc_dir.join("comm")) {
            if comm.trim() == target_comm && process_matches_uid(&proc_dir, my_euid) {
                unsafe {
                    if libc::kill(pid, sig) == 0 {
                        sent = true;
                    }
                }
            }
        }
    }
    sent
}

fn build_osc_payload(tokens: &HashMap<String, (u8, u8, u8)>) -> String {
    let mut s = String::with_capacity(512);
    for idx in 0..16 {
        if let Some(&(r, g, b)) = tokens.get(&format!("ansi{idx}")) {
            s.push_str(&format!("\x1b]4;{idx};#{r:02x}{g:02x}{b:02x}\x07"));
        }
    }
    if let Some(&(r, g, b)) = tokens.get("text") {
        s.push_str(&format!("\x1b]10;#{r:02x}{g:02x}{b:02x}\x07"));
    }
    if let Some(&(r, g, b)) = tokens.get("bg") {
        s.push_str(&format!("\x1b]11;#{r:02x}{g:02x}{b:02x}\x07"));
    }
    if let Some(&(r, g, b)) = tokens.get("accent") {
        s.push_str(&format!("\x1b]12;#{r:02x}{g:02x}{b:02x}\x07"));
    }
    s
}

/// Decodes Linux `tty_nr` from `/proc/<pid>/stat` (field 7) into `(major, minor)`.
fn decode_tty_nr(tty_nr: u64) -> (u32, u32) {
    let major = ((tty_nr >> 8) & 0xfff) as u32;
    let minor = ((tty_nr & 0xff) | ((tty_nr >> 12) & 0xfff00)) as u32;
    (major, minor)
}

/// Parses `(comm, tty_nr)` from a `/proc/<pid>/stat` line.
/// Handles spaces and parentheses inside `comm` by splitting on the last `')'`.
fn parse_proc_stat(stat: &str) -> Option<(String, u64)> {
    let lparen = stat.find('(')?;
    let rparen = stat.rfind(')')?;
    if rparen <= lparen {
        return None;
    }
    let comm = stat[lparen + 1..rparen].to_string();
    let rest = stat.get(rparen + 2..)?;
    // Fields after ") " start at field 3 (state):
    // [0]=state(3), [1]=ppid(4), [2]=pgrp(5), [3]=session(6), [4]=tty_nr(7)
    let tty_str = rest.split_whitespace().nth(4)?;
    let tty_i64: i64 = tty_str.parse().ok()?;
    let tty_nr = if tty_i64 > 0 { tty_i64 as u64 } else { 0 };
    Some((comm, tty_nr))
}

/// Returns true for non-interactive listener daemons whose PTYs must never receive OSC codes.
fn is_excluded_daemon_comm(comm: &str) -> bool {
    matches!(
        comm,
        "kwrited" | "kded5" | "kded6" | "systemd" | "dbus-daemon" | "dbus-broker"
    ) || comm.starts_with("kwrited")
}

/// Pure filter helper: removes any PTY minor held by excluded daemons (e.g. `kwrited`).
fn filter_pty_set(
    candidates: std::collections::HashSet<u32>,
    excluded: &std::collections::HashSet<u32>,
) -> std::collections::HashSet<u32> {
    candidates
        .into_iter()
        .filter(|m| !excluded.contains(m))
        .collect()
}

/// Collects Unix98 PTY minor numbers (`/dev/pts/<minor>`, major 136) that belong to
/// live interactive user processes, strictly excluding `kwrited` and similar daemons
/// (both by controlling `tty_nr` and by inspecting `/proc/<pid>/fd/*`).
fn collect_active_terminal_ptys(my_uid: u32) -> std::collections::HashSet<u32> {
    use std::collections::HashSet;

    let mut candidates: HashSet<u32> = HashSet::new();
    let mut excluded: HashSet<u32> = HashSet::new();

    let Ok(proc_entries) = fs::read_dir("/proc") else {
        return candidates;
    };

    for entry in proc_entries.flatten() {
        let name = entry.file_name();
        let Some(pid_str) = name.to_str() else { continue };
        if !pid_str.chars().all(|c| c.is_ascii_digit()) {
            continue;
        }
        let pid_path = entry.path();
        let Ok(meta) = fs::metadata(&pid_path) else { continue };
        if meta.uid() != my_uid {
            continue;
        }
        let Ok(stat) = fs::read_to_string(pid_path.join("stat")) else { continue };
        let Some((comm, tty_nr)) = parse_proc_stat(&stat) else { continue };

        let is_kwrited = comm.starts_with("kwrited");
        if is_kwrited {
            if tty_nr > 0 {
                let (maj, min) = decode_tty_nr(tty_nr);
                if maj == 136 {
                    excluded.insert(min);
                }
            }
            if let Ok(fds) = fs::read_dir(pid_path.join("fd")) {
                for fd_entry in fds.flatten() {
                    if let Ok(target) = fs::read_link(fd_entry.path()) {
                        if let Some(s) = target.to_str() {
                            if let Some(rest) = s.strip_prefix("/dev/pts/") {
                                if let Ok(minor) = rest.parse::<u32>() {
                                    excluded.insert(minor);
                                }
                            }
                        }
                    }
                }
            }
            continue;
        }

        if is_excluded_daemon_comm(&comm) {
            continue;
        }

        if tty_nr > 0 {
            let (maj, min) = decode_tty_nr(tty_nr);
            if maj == 136 {
                candidates.insert(min);
            }
        }
    }

    filter_pty_set(candidates, &excluded)
}

/// Safely broadcasts OSC 4/10/11/12 sequences only to active interactive user terminal PTYs
/// using O_WRONLY | O_NONBLOCK | O_NOCTTY so it can never block or spam `kwrited`.
fn broadcast_osc_to_ptys(tokens: &HashMap<String, (u8, u8, u8)>) -> usize {
    let payload = build_osc_payload(tokens);
    let bytes = payload.as_bytes();
    let my_uid = unsafe { libc::geteuid() };
    let allowed = collect_active_terminal_ptys(my_uid);
    if allowed.is_empty() {
        return 0;
    }

    let Ok(entries) = fs::read_dir("/dev/pts") else { return 0 };
    let mut count = 0usize;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else { continue };
        let Ok(minor) = name_str.parse::<u32>() else { continue };
        if !allowed.contains(&minor) {
            continue;
        }
        let path = entry.path();
        let Ok(meta) = fs::metadata(&path) else { continue };
        if meta.uid() != my_uid {
            continue;
        }
        if let Ok(mut f) = OpenOptions::new()
            .write(true)
            .custom_flags(libc::O_NONBLOCK | libc::O_NOCTTY)
            .open(&path)
        {
            if f.write_all(bytes).is_ok() {
                count += 1;
            }
        }
    }
    count
}

/// Strips any existing `# BEGIN QuickShellUA`..`# END QuickShellUA` block and
/// any legacy inline `# QuickShellUA` lines.
fn strip_managed_lines(existing: &str) -> (String, bool) {
    let mut kept: Vec<&str> = Vec::new();
    let mut in_block = false;
    let mut removed = false;
    for line in existing.lines() {
        let trimmed = line.trim();
        if trimmed == BLOCK_BEGIN {
            in_block = true;
            removed = true;
            continue;
        }
        if in_block {
            if trimmed == BLOCK_END {
                in_block = false;
            }
            continue;
        }
        if line.contains(LEGACY_TERM_MARKER) {
            removed = true;
            continue;
        }
        kept.push(line);
    }
    while kept.last().is_some_and(|l| l.trim().is_empty()) {
        kept.pop();
    }
    let mut out = kept.join("\n");
    if !out.is_empty() {
        out.push('\n');
    }
    (out, removed)
}

/// Ensures a clean multi-line `# BEGIN QuickShellUA` / `<directive>` / `# END QuickShellUA`
/// block (zero inline `#` comments!) exists at the very end of `conf_path`.
/// Automatically migrates any legacy inline `# QuickShellUA` line.
pub fn ensure_managed_block(conf_path: &Path, directive: &str) -> Result<bool, String> {
    let existing = fs::read_to_string(conf_path).unwrap_or_default();
    let block = format!("{BLOCK_BEGIN}\n{directive}\n{BLOCK_END}\n");

    let (base, had_managed) = strip_managed_lines(&existing);
    // If user already manually included the exact directive outside our managed block, don't duplicate
    if !had_managed && base.lines().any(|l| l.trim() == directive) {
        return Ok(false);
    }

    let desired = if base.is_empty() {
        block
    } else {
        format!("{base}\n{block}")
    };

    if desired == existing {
        return Ok(false);
    }

    if conf_path.is_file() {
        let fname = conf_path.file_name().and_then(|s| s.to_str()).unwrap_or("conf");
        let bak = conf_path.with_file_name(format!("{fname}.quickshellua.bak"));
        if !bak.exists() {
            let _ = fs::copy(conf_path, &bak);
        }
    }
    atomic_write(conf_path, &desired)?;
    Ok(true)
}

pub fn remove_managed_block(conf_path: &Path) -> Result<bool, String> {
    if !conf_path.is_file() {
        return Ok(false);
    }
    let existing =
        fs::read_to_string(conf_path).map_err(|e| format!("read {}: {e}", conf_path.display()))?;
    let (cleaned, changed) = strip_managed_lines(&existing);
    if !changed {
        return Ok(false);
    }
    atomic_write(conf_path, &cleaned)?;
    Ok(true)
}

fn render_konsole_scheme(tokens: &HashMap<String, (u8, u8, u8)>) -> String {
    let mut s = String::from("[General]\nDescription=QuickShellUA\nOpacity=1\n\n");
    let entries = [
        ("Background", "bg"),
        ("BackgroundIntense", "surface"),
        ("Foreground", "text"),
        ("ForegroundIntense", "text"),
        ("Color0", "ansi0"),
        ("Color0Intense", "ansi8"),
        ("Color1", "ansi1"),
        ("Color1Intense", "ansi9"),
        ("Color2", "ansi2"),
        ("Color2Intense", "ansi10"),
        ("Color3", "ansi3"),
        ("Color3Intense", "ansi11"),
        ("Color4", "ansi4"),
        ("Color4Intense", "ansi12"),
        ("Color5", "ansi5"),
        ("Color5Intense", "ansi13"),
        ("Color6", "ansi6"),
        ("Color6Intense", "ansi14"),
        ("Color7", "ansi7"),
        ("Color7Intense", "ansi15"),
    ];
    for (sec, tok) in entries {
        if let Some(&(r, g, b)) = tokens.get(tok) {
            s.push_str(&format!("[{sec}]\nColor={r},{g},{b}\n\n"));
        }
    }
    s
}

pub fn apply_targets(pal: &SavedPalette, requested: &[String]) -> ApplyReport {
    let all_defaults = ["hyprland", "gtk", "qt", "terminal", "editor"];
    let target_set: HashSet<String> = if requested.is_empty() {
        all_defaults.iter().map(|s| s.to_string()).collect()
    } else {
        requested
            .iter()
            .map(|s| s.trim().to_ascii_lowercase())
            .filter(|s| !s.is_empty())
            .collect()
    };

    let tokens = build_token_map(pal);
    let cfg = config_home();
    let cache = cache_theme_dir();
    let data = data_home();
    let mut applied = Vec::new();
    let mut skipped = Vec::new();
    let mut files = Vec::new();
    let mut osc_ptys = 0usize;

    // Always keep ~/.cache/quickshell-theme/palette.json up to date for wave & tools
    let _ = fs::create_dir_all(&cache);

    // 1. Hyprland
    if target_set.contains("hyprland") {
        let hypr_lua = cfg.join("hypr/quickshellua-colors.lua");
        let rendered_lua = render_template(TMPL_HYPR_LUA, &tokens);
        if atomic_write(&hypr_lua, &rendered_lua).is_ok() {
            files.push(hypr_lua.to_string_lossy().to_string());
        }
        // Live borders & shadow (Hyprland 0.57+ eval with <=0.56 --batch fallback)
        let _ = hypr_apply_borders(
            &render_template("{{accent.hypr(ee)}}", &tokens),
            &render_template("{{secondary.hypr(ee)}}", &tokens),
            &render_template("{{border.hypr(aa)}}", &tokens),
            &render_template("{{bg.hypr(99)}}", &tokens),
        );
        applied.push("hyprland".to_string());
    } else {
        skipped.push("hyprland".to_string());
    }

    // 2. GTK 3 & GTK 4
    if target_set.contains("gtk") {
        let rendered = render_template(TMPL_GTK_CSS, &tokens);
        let gtk3_colors = cfg.join("gtk-3.0/quickshellua.css");
        let gtk4_colors = cfg.join("gtk-4.0/quickshellua.css");
        let cache_gtk = cache.join("gtk-colors.css");
        let mut ok = false;
        if atomic_write(&gtk3_colors, &rendered).is_ok() {
            let _ = ensure_gtk_import_in_file(&cfg.join("gtk-3.0/gtk.css"));
            files.push(gtk3_colors.to_string_lossy().to_string());
            ok = true;
        }
        if atomic_write(&gtk4_colors, &rendered).is_ok() {
            let _ = ensure_gtk_import_in_file(&cfg.join("gtk-4.0/gtk.css"));
            files.push(gtk4_colors.to_string_lossy().to_string());
            ok = true;
        }
        if atomic_write(&cache_gtk, &rendered).is_ok() {
            files.push(cache_gtk.to_string_lossy().to_string());
        }
        if ok {
            applied.push("gtk".to_string());
        } else {
            skipped.push("gtk".to_string());
        }
    } else {
        skipped.push("gtk".to_string());
    }

    // 3. Qt5 / Qt6 / KDE color scheme
    if target_set.contains("qt") {
        let qt_rendered = render_template(TMPL_QT_CONF, &tokens);
        let kde_rendered = render_template(TMPL_KDE_COLORS, &tokens);
        let qt5_path = cfg.join("qt5ct/colors/QuickShellUA.conf");
        let qt6_path = cfg.join("qt6ct/colors/QuickShellUA.conf");
        let kde_path = data.join("color-schemes/QuickShellUA.colors");

        let mut ok = false;
        if atomic_write(&qt5_path, &qt_rendered).is_ok() {
            update_qtct_conf(&cfg.join("qt5ct/qt5ct.conf"), &qt5_path);
            files.push(qt5_path.to_string_lossy().to_string());
            ok = true;
        }
        if atomic_write(&qt6_path, &qt_rendered).is_ok() {
            update_qtct_conf(&cfg.join("qt6ct/qt6ct.conf"), &qt6_path);
            files.push(qt6_path.to_string_lossy().to_string());
            ok = true;
        }
        if atomic_write(&kde_path, &kde_rendered).is_ok() {
            files.push(kde_path.to_string_lossy().to_string());
            ok = true;
        }
        if ok {
            applied.push("qt".to_string());
        } else {
            skipped.push("qt".to_string());
        }
    } else {
        skipped.push("qt".to_string());
    }

    // 4. Terminals (Kitty, Foot, Alacritty, Ghostty)
    if target_set.contains("terminal") {
        let kitty_txt = render_template(TMPL_KITTY, &tokens);
        let foot_txt = render_template(TMPL_FOOT, &tokens);
        let alacritty_txt = render_template(TMPL_ALACRITTY, &tokens);
        let ghostty_txt = render_template(TMPL_GHOSTTY, &tokens);

        // Always publish in ~/.cache/quickshell-theme/
        for (name, txt) in [
            ("kitty-colors.conf", &kitty_txt),
            ("foot-colors.ini", &foot_txt),
            ("alacritty-colors.toml", &alacritty_txt),
            ("ghostty-theme", &ghostty_txt),
        ] {
            let p = cache.join(name);
            if atomic_write(&p, txt).is_ok() {
                files.push(p.to_string_lossy().to_string());
            }
        }

        // Write into config dirs of installed/configured terminals + auto-include (clean block, no inline #)
        if which_exists("kitty") || cfg.join("kitty").is_dir() {
            let p = cfg.join("kitty/quickshellua-colors.conf");
            if atomic_write(&p, &kitty_txt).is_ok() {
                files.push(p.to_string_lossy().to_string());
                let kitty_main = cfg.join("kitty/kitty.conf");
                let _ = ensure_managed_block(&kitty_main, KITTY_DIRECTIVE);
                let _ = signal_processes_by_comm("kitty", libc::SIGUSR1);
            }
        }
        if which_exists("foot") || cfg.join("foot").is_dir() {
            let p = cfg.join("foot/quickshellua-colors.ini");
            if atomic_write(&p, &foot_txt).is_ok() {
                files.push(p.to_string_lossy().to_string());
                let foot_main = cfg.join("foot/foot.ini");
                if foot_main.is_file() {
                    let _ = ensure_managed_block(&foot_main, FOOT_DIRECTIVE);
                }
            }
        }
        if which_exists("alacritty") || cfg.join("alacritty").is_dir() {
            let p = cfg.join("alacritty/quickshellua-colors.toml");
            if atomic_write(&p, &alacritty_txt).is_ok() {
                files.push(p.to_string_lossy().to_string());
                let al_main = cfg.join("alacritty/alacritty.toml");
                if al_main.is_file() {
                    let existing = fs::read_to_string(&al_main).unwrap_or_default();
                    let (base, _) = strip_managed_lines(&existing);
                    if !base.contains("general.import") {
                        let _ = ensure_managed_block(&al_main, ALACRITTY_DIRECTIVE);
                    }
                }
            }
        }
        if which_exists("ghostty") || cfg.join("ghostty").is_dir() {
            let p = cfg.join("ghostty/themes/quickshellua");
            if atomic_write(&p, &ghostty_txt).is_ok() {
                files.push(p.to_string_lossy().to_string());
                let gh_main = cfg.join("ghostty/config");
                if gh_main.is_file() {
                    let _ = ensure_managed_block(&gh_main, GHOSTTY_DIRECTIVE);
                }
            }
        }
        if which_exists("konsole") || data.join("konsole").is_dir() {
            let p = data.join("konsole/QuickShellUA.colorscheme");
            if atomic_write(&p, &render_konsole_scheme(&tokens)).is_ok() {
                files.push(p.to_string_lossy().to_string());
            }
        }
        // Live recolor all open user terminal PTYs immediately via OSC 4/10/11/12
        osc_ptys = broadcast_osc_to_ptys(&tokens);
        applied.push("terminal".to_string());
    } else {
        skipped.push("terminal".to_string());
    }

    // 5. Editor (Neovim Lua + universal CSS)
    if target_set.contains("editor") {
        let nvim_path = cache.join("nvim-colors.lua");
        let css_path = cache.join("palette.css");
        let mut ok = false;
        if atomic_write(&nvim_path, &render_template(TMPL_NVIM_LUA, &tokens)).is_ok() {
            files.push(nvim_path.to_string_lossy().to_string());
            ok = true;
        }
        if atomic_write(&css_path, &render_template(TMPL_PALETTE_CSS, &tokens)).is_ok() {
            files.push(css_path.to_string_lossy().to_string());
            ok = true;
        }
        if ok {
            applied.push("editor".to_string());
        } else {
            skipped.push("editor".to_string());
        }
    } else {
        skipped.push("editor".to_string());
    }

    // 6. Custom user templates in ~/.config/quickshell/theme-templates/templates.json
    let custom_dir = cfg.join("quickshell/theme-templates");
    let custom_cfg = custom_dir.join("templates.json");
    if custom_cfg.is_file() {
        if let Ok(raw) = fs::read_to_string(&custom_cfg) {
            if let Ok(entries) = serde_json::from_str::<Vec<CustomTemplateEntry>>(&raw) {
                let mut custom_ok = false;
                for entry in entries {
                    let tmpl_path = custom_dir.join(&entry.template);
                    if let Ok(tmpl_src) = fs::read_to_string(&tmpl_path) {
                        let out_path = expand_path(&entry.output);
                        let rendered = render_template(&tmpl_src, &tokens);
                        if atomic_write(&out_path, &rendered).is_ok() {
                            files.push(out_path.to_string_lossy().to_string());
                            custom_ok = true;
                        }
                    }
                }
                if custom_ok {
                    applied.push("custom".to_string());
                }
            }
        }
    }

    ApplyReport {
        ok: true,
        applied,
        skipped,
        files,
        osc_ptys,
        error: None,
    }
}

fn cmd_apply(args: &[String]) -> i32 {
    let mut targets: Vec<String> = Vec::new();
    let mut palette_path = cache_theme_dir().join("palette.json");

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--targets" => {
                i += 1;
                if i < args.len() {
                    targets = args[i]
                        .split(',')
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .collect();
                }
            }
            "--palette" => {
                i += 1;
                if i < args.len() {
                    palette_path = expand_path(&args[i]);
                }
            }
            _ => {}
        }
        i += 1;
    }

    let raw = match fs::read_to_string(&palette_path) {
        Ok(s) => s,
        Err(e) => {
            let err = ApplyReport {
                ok: false,
                applied: Vec::new(),
                skipped: Vec::new(),
                files: Vec::new(),
                osc_ptys: 0,
                error: Some(format!("cannot read {}: {e}", palette_path.display())),
            };
            println!("{}", serde_json::to_string(&err).unwrap_or_default());
            return 1;
        }
    };

    let pal: SavedPalette = match serde_json::from_str(&raw) {
        Ok(p) => p,
        Err(e) => {
            let err = ApplyReport {
                ok: false,
                applied: Vec::new(),
                skipped: Vec::new(),
                files: Vec::new(),
                osc_ptys: 0,
                error: Some(format!("invalid palette JSON: {e}")),
            };
            println!("{}", serde_json::to_string(&err).unwrap_or_default());
            return 1;
        }
    };

    let report = apply_targets(&pal, &targets);
    println!("{}", serde_json::to_string(&report).unwrap_or_default());
    if report.ok { 0 } else { 1 }
}

fn cmd_status() -> i32 {
    let cfg = config_home();
    let cache = cache_theme_dir();
    let pal_path = cache.join("palette.json");

    let mut targets = HashMap::new();

    // Hyprland
    let hypr_avail = hypr_ipc::is_available() || cfg.join("hypr").is_dir();
    let hypr_cfg = cfg.join("hypr/quickshellua-colors.lua").is_file();
    targets.insert(
        "hyprland".to_string(),
        TargetStatus {
            available: hypr_avail,
            configured: hypr_cfg,
            detail: if hypr_avail { "Hyprland".to_string() } else { "not found".to_string() },
        },
    );

    // GTK 3/4
    let gtk_avail = true;
    let gtk_cfg = cfg.join("gtk-3.0/quickshellua.css").is_file()
        || cfg.join("gtk-4.0/quickshellua.css").is_file();
    targets.insert(
        "gtk".to_string(),
        TargetStatus {
            available: gtk_avail,
            configured: gtk_cfg,
            detail: "GTK 3/4".to_string(),
        },
    );

    // Qt5/Qt6/KDE
    let qt5 = which_exists("qt5ct") || cfg.join("qt5ct").is_dir();
    let qt6 = which_exists("qt6ct") || cfg.join("qt6ct").is_dir();
    let mut qt_parts = Vec::new();
    if qt5 { qt_parts.push("qt5ct"); }
    if qt6 { qt_parts.push("qt6ct"); }
    if qt_parts.is_empty() { qt_parts.push("KDE color-scheme"); }
    targets.insert(
        "qt".to_string(),
        TargetStatus {
            available: qt5 || qt6 || data_home().join("color-schemes").is_dir(),
            configured: cfg.join("qt6ct/colors/QuickShellUA.conf").is_file()
                || data_home().join("color-schemes/QuickShellUA.colors").is_file(),
            detail: qt_parts.join(", "),
        },
    );

    // Terminals
    let mut terms = Vec::new();
    for t in ["kitty", "foot", "alacritty", "ghostty", "konsole"] {
        if which_exists(t) || cfg.join(t).is_dir() {
            terms.push(t);
        }
    }
    targets.insert(
        "terminal".to_string(),
        TargetStatus {
            available: !terms.is_empty(),
            configured: cache.join("kitty-colors.conf").is_file(),
            detail: if terms.is_empty() { "none detected".to_string() } else { terms.join(", ") },
        },
    );

    // Editor
    let nvim = which_exists("nvim") || cfg.join("nvim").is_dir();
    targets.insert(
        "editor".to_string(),
        TargetStatus {
            available: nvim,
            configured: cache.join("nvim-colors.lua").is_file(),
            detail: if nvim { "Neovim + CSS".to_string() } else { "CSS / JSON".to_string() },
        },
    );

    let report = StatusReport {
        ok: true,
        palette_exists: pal_path.is_file(),
        palette_path: pal_path.to_string_lossy().to_string(),
        targets,
    };
    println!("{}", serde_json::to_string(&report).unwrap_or_default());
    0
}

fn cmd_reset() -> i32 {
    let cfg = config_home();
    let mut reset = Vec::new();

    if remove_gtk_import_from_file(&cfg.join("gtk-3.0/gtk.css")).unwrap_or(false) {
        reset.push("gtk-3.0".to_string());
    }
    if remove_gtk_import_from_file(&cfg.join("gtk-4.0/gtk.css")).unwrap_or(false) {
        reset.push("gtk-4.0".to_string());
    }
    if remove_managed_block(&cfg.join("kitty/kitty.conf")).unwrap_or(false) {
        let _ = signal_processes_by_comm("kitty", libc::SIGUSR1);
        reset.push("kitty".to_string());
    }
    if remove_managed_block(&cfg.join("foot/foot.ini")).unwrap_or(false) {
        reset.push("foot".to_string());
    }
    if remove_managed_block(&cfg.join("alacritty/alacritty.toml")).unwrap_or(false) {
        reset.push("alacritty".to_string());
    }
    if remove_managed_block(&cfg.join("ghostty/config")).unwrap_or(false) {
        reset.push("ghostty".to_string());
    }
    if hypr_apply_borders(
        "rgba(33ccffee)",
        "rgba(00ff99ee)",
        "rgba(595959aa)",
        "rgba(1a1a1aee)",
    ) {
        reset.push("hyprland".to_string());
    }

    let report = ResetReport { ok: true, reset };
    println!("{}", serde_json::to_string(&report).unwrap_or_default());
    0
}

pub fn run_theme(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage:\n  qsua theme apply [--targets hyprland,gtk,qt,terminal,editor] [--palette <path>]\n  qsua theme status\n  qsua theme reset");
        return 2;
    }
    match args[0].as_str() {
        "apply" => cmd_apply(&args[1..]),
        "status" => cmd_status(),
        "reset" => cmd_reset(),
        "-h" | "--help" | "help" => {
            println!("qsua theme — Matugen-style system theme templater for QuickShellUA");
            println!("  qsua theme apply [--targets hyprland,gtk,qt,terminal,editor] [--palette <path>]");
            println!("  qsua theme status");
            println!("  qsua theme reset");
            0
        }
        other => {
            eprintln!("Unknown theme subcommand: {other}");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::palette::rgb_hex;

    fn sample_palette(mode: &str) -> SavedPalette {
        if mode == "light" {
            SavedPalette {
                mode: "light".into(),
                scheme: "fidelity".into(),
                background: "#f4f6fa".into(),
                surface: "#e6ebf2".into(),
                surface_elevated: "#d8e0ec".into(),
                accent: "#2d6cdf".into(),
                secondary_accent: "#8c4fd9".into(),
                secondary: "#8c4fd9".into(),
                tertiary: "#1c8a7d".into(),
                on_accent: "#ffffff".into(),
                text: "#151923".into(),
                secondary_text: "#4c5566".into(),
                border: "#b8c2d4".into(),
                success: "#1e7a46".into(),
                warning: "#9a6300".into(),
                error: "#c22b44".into(),
            }
        } else {
            SavedPalette {
                mode: "dark".into(),
                scheme: "fidelity".into(),
                background: "#0a0e14".into(),
                surface: "#151b24".into(),
                surface_elevated: "#202835".into(),
                accent: "#79adf2".into(),
                secondary_accent: "#df9e62".into(),
                secondary: "#df9e62".into(),
                tertiary: "#66b9c8".into(),
                on_accent: "#06090f".into(),
                text: "#eef2f8".into(),
                secondary_text: "#a6b0c0".into(),
                border: "#3b4658".into(),
                success: "#72d699".into(),
                warning: "#f0c869".into(),
                error: "#f27488".into(),
            }
        }
    }

    #[test]
    fn template_placeholder_formats() {
        let pal = sample_palette("dark");
        let tokens = build_token_map(&pal);
        let tmpl = "hex={{accent.hex}} bare={{accent.hex_stripped}} rgb={{accent.rgb}} rgba={{accent.rgba(0.85)}} hypr={{accent.hypr}} hyprA={{accent.hypr(ee)}}";
        let rendered = render_template(tmpl, &tokens);
        assert_eq!(
            rendered,
            "hex=#79adf2 bare=79adf2 rgb=121, 173, 242 rgba=rgba(121, 173, 242, 0.85) hypr=rgba(79adf2ff) hyprA=rgba(79adf2ee)"
        );
    }

    #[test]
    fn ansi16_wcag_contrast() {
        for mode in ["dark", "light"] {
            let pal = sample_palette(mode);
            let bg = parse_hex_rgb(&pal.background).unwrap();
            let ansi = generate_ansi16(&pal);
            // All 14 foreground ANSI slots (1..=7, 9..=15) must meet WCAG >= 4.5 on bg
            for idx in (1..=7).chain(9..=15) {
                let r = contrast_ratio(ansi[idx], bg);
                assert!(
                    r >= 4.5,
                    "ANSI {idx} ({}) contrast on {} ({mode}) = {r:.2} < 4.5",
                    rgb_hex(ansi[idx]),
                    pal.background
                );
            }
        }
    }

    #[test]
    fn gtk_import_idempotent_add_and_remove() {
        let dir = env::temp_dir().join(format!("qsua-gtk-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let gtk_css = dir.join("gtk.css");
        fs::write(&gtk_css, "/* user custom */\nwindow { padding: 2px; }\n").unwrap();

        assert!(ensure_gtk_import_in_file(&gtk_css).unwrap());
        // Second call must be a no-op (no duplicate)
        assert!(!ensure_gtk_import_in_file(&gtk_css).unwrap());
        let mid = fs::read_to_string(&gtk_css).unwrap();
        assert_eq!(mid.matches(GTK_IMPORT_MARKER).count(), 1);
        assert!(mid.contains("window { padding: 2px; }"));

        // Removal must leave user CSS intact
        assert!(remove_gtk_import_from_file(&gtk_css).unwrap());
        assert!(!remove_gtk_import_from_file(&gtk_css).unwrap());
        let after = fs::read_to_string(&gtk_css).unwrap();
        assert!(!after.contains(GTK_IMPORT_MARKER));
        assert!(after.contains("window { padding: 2px; }"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn kitty_include_idempotent_add_and_remove() {
        let dir = env::temp_dir().join(format!("qsua-kitty-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let conf = dir.join("kitty.conf");
        // Seed with legacy broken inline-comment line to test automatic migration
        fs::write(&conf, "font_size 12.0\ninclude quickshellua-colors.conf # QuickShellUA\n").unwrap();

        assert!(ensure_managed_block(&conf, KITTY_DIRECTIVE).unwrap());
        // Second call must be a no-op
        assert!(!ensure_managed_block(&conf, KITTY_DIRECTIVE).unwrap());
        let mid = fs::read_to_string(&conf).unwrap();
        assert!(!mid.contains("# QuickShellUA"));
        assert!(mid.contains("# BEGIN QuickShellUA\ninclude quickshellua-colors.conf\n# END QuickShellUA\n"));
        assert!(mid.contains("font_size 12.0"));

        assert!(remove_managed_block(&conf).unwrap());
        assert!(!remove_managed_block(&conf).unwrap());
        let after = fs::read_to_string(&conf).unwrap();
        assert!(!after.contains("QuickShellUA"));
        assert!(!after.contains("quickshellua-colors.conf"));
        assert!(after.contains("font_size 12.0"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn osc_payload_contains_4_10_11_12() {
        let pal = sample_palette("dark");
        let tokens = build_token_map(&pal);
        let osc = build_osc_payload(&tokens);
        assert!(osc.contains("\x1b]4;0;#"));
        assert!(osc.contains("\x1b]4;15;#"));
        assert!(osc.contains("\x1b]10;#eef2f8\x07"));
        assert!(osc.contains("\x1b]11;#0a0e14\x07"));
        assert!(osc.contains("\x1b]12;#79adf2\x07"));
    }

    #[test]
    fn decode_tty_nr_unix98_pty_major_136() {
        // major=136, minor=0 -> (136 << 8) | 0 = 34816
        assert_eq!(decode_tty_nr(136 << 8), (136, 0));
        // major=136, minor=7 -> (136 << 8) | 7 = 34823
        assert_eq!(decode_tty_nr((136 << 8) | 7), (136, 7));
        // high minor bits: major=136, minor=300 (0x12c -> low 0x2c, high 0x100 << 12)
        let encoded = (136u64 << 8) | (300u64 & 0xff) | ((300u64 & 0xfff00) << 12);
        assert_eq!(decode_tty_nr(encoded), (136, 300));
    }

    #[test]
    fn parse_proc_stat_and_filter_kwrited() {
        use std::collections::HashSet;

        let stat_zsh = "1234 (zsh) S 1000 1234 1234 34819 1234 4194304";
        let (comm, tty) = parse_proc_stat(stat_zsh).expect("zsh stat");
        assert_eq!(comm, "zsh");
        assert_eq!(decode_tty_nr(tty), (136, 3));
        assert!(!is_excluded_daemon_comm(&comm));

        let stat_parens = "5678 (my (term)) S 1000 5678 5678 34821 5678 0";
        let (comm2, tty2) = parse_proc_stat(stat_parens).expect("parens stat");
        assert_eq!(comm2, "my (term)");
        assert_eq!(decode_tty_nr(tty2), (136, 5));

        let stat_kwrited = "9999 (kwrited) S 1 9999 9999 34820 9999 0";
        let (comm3, tty3) = parse_proc_stat(stat_kwrited).expect("kwrited stat");
        assert_eq!(comm3, "kwrited");
        assert_eq!(decode_tty_nr(tty3), (136, 4));
        assert!(is_excluded_daemon_comm(&comm3));
        assert!(is_excluded_daemon_comm("kded6"));
        assert!(is_excluded_daemon_comm("systemd"));

        let candidates: HashSet<u32> = [3, 4, 5].into_iter().collect();
        let excluded: HashSet<u32> = [4].into_iter().collect();
        let filtered = filter_pty_set(candidates, &excluded);
        assert!(filtered.contains(&3));
        assert!(filtered.contains(&5));
        assert!(!filtered.contains(&4));
    }
}
