//! Centralized XDG / declarative / legacy path resolution for `qsua`.
//!
//! Mirrors `components/Paths.qml` so QML, Rust (`qsua`), and Python helpers
//! agree 1-to-1 on mutable directories across:
//! - Legacy writable trees (`~/.config/quickshell` with `settings.json`);
//! - Immutable / declarative packages (`/nix/store/*`, `/usr/*`, `QSUA_IMMUTABLE=1`);
//! - Explicit environment overrides (`QSUA_CONFIG_DIR`, `QSUA_STATE_DIR`,
//!   `QSUA_DATA_DIR`, `QSUA_CACHE_DIR`, `QSUA_SHELL_DIR`).

use std::env;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Default)]
pub struct PathEnv {
    pub qsua_immutable: Option<String>,
    pub qsua_shell_dir: Option<String>,
    pub qsua_config_dir: Option<String>,
    pub qsua_state_dir: Option<String>,
    pub qsua_data_dir: Option<String>,
    pub qsua_cache_dir: Option<String>,
    pub xdg_config_home: Option<String>,
    pub xdg_state_home: Option<String>,
    pub xdg_data_home: Option<String>,
    pub xdg_cache_home: Option<String>,
    pub home: Option<String>,
    pub exe_path: Option<PathBuf>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedPaths {
    pub immutable: bool,
    pub legacy_layout: bool,
    pub shell_root: PathBuf,
    pub config_dir: PathBuf,
    pub state_dir: PathBuf,
    pub data_dir: PathBuf,
    pub cache_dir: PathBuf,
}

impl PathEnv {
    pub fn from_process() -> Self {
        Self {
            qsua_immutable: env::var("QSUA_IMMUTABLE").ok(),
            qsua_shell_dir: env::var("QSUA_SHELL_DIR").ok(),
            qsua_config_dir: env::var("QSUA_CONFIG_DIR").ok(),
            qsua_state_dir: env::var("QSUA_STATE_DIR").ok(),
            qsua_data_dir: env::var("QSUA_DATA_DIR").ok(),
            qsua_cache_dir: env::var("QSUA_CACHE_DIR").ok(),
            xdg_config_home: env::var("XDG_CONFIG_HOME").ok(),
            xdg_state_home: env::var("XDG_STATE_HOME").ok(),
            xdg_data_home: env::var("XDG_DATA_HOME").ok(),
            xdg_cache_home: env::var("XDG_CACHE_HOME").ok(),
            home: env::var("HOME").ok(),
            exe_path: env::current_exe().ok(),
        }
    }
}

fn clean_opt(v: &Option<String>) -> Option<PathBuf> {
    let raw = v.as_deref()?.trim();
    if raw.is_empty() {
        None
    } else {
        Some(PathBuf::from(raw))
    }
}

fn is_store_or_system_path(p: &Path) -> bool {
    let s = p.to_string_lossy();
    s.starts_with("/nix/store/") || s.starts_with("/usr/") || s == "/usr"
}

pub fn resolve_with(pe: &PathEnv) -> ResolvedPaths {
    let home = clean_opt(&pe.home).unwrap_or_else(|| PathBuf::from("/tmp"));
    let xdg_cfg = clean_opt(&pe.xdg_config_home).unwrap_or_else(|| home.join(".config"));
    let xdg_state =
        clean_opt(&pe.xdg_state_home).unwrap_or_else(|| home.join(".local").join("state"));
    let xdg_data =
        clean_opt(&pe.xdg_data_home).unwrap_or_else(|| home.join(".local").join("share"));
    let xdg_cache = clean_opt(&pe.xdg_cache_home).unwrap_or_else(|| home.join(".cache"));

    let legacy_default_shell = xdg_cfg.join("quickshell");

    let shell_root = if let Some(explicit) = clean_opt(&pe.qsua_shell_dir) {
        explicit
    } else if let Some(ref exe) = pe.exe_path {
        if let Some(cand) = exe
            .parent()
            .and_then(|p| p.parent())
            .filter(|root| root.join("shell.qml").is_file())
        {
            cand.to_path_buf()
        } else if is_store_or_system_path(exe)
            && Path::new("/usr/share/quickshellua/shell.qml").is_file()
        {
            PathBuf::from("/usr/share/quickshellua")
        } else {
            legacy_default_shell.clone()
        }
    } else {
        legacy_default_shell.clone()
    };

    let env_imm = pe
        .qsua_immutable
        .as_deref()
        .map(|s| {
            let t = s.trim();
            t == "1" || t.eq_ignore_ascii_case("true")
        })
        .unwrap_or(false);

    let exe_imm = pe
        .exe_path
        .as_deref()
        .map(is_store_or_system_path)
        .unwrap_or(false);

    let immutable = env_imm || exe_imm || is_store_or_system_path(&shell_root);

    let legacy_layout = !immutable
        && (shell_root.join("settings.json").is_file() || shell_root == legacy_default_shell);

    let config_dir = if let Some(explicit) = clean_opt(&pe.qsua_config_dir) {
        explicit
    } else if legacy_layout {
        shell_root.clone()
    } else {
        xdg_cfg.join("quickshellua")
    };

    let state_dir = if let Some(explicit) = clean_opt(&pe.qsua_state_dir) {
        explicit
    } else if legacy_layout {
        shell_root.clone()
    } else {
        xdg_state.join("quickshellua")
    };

    let data_dir = clean_opt(&pe.qsua_data_dir).unwrap_or_else(|| xdg_data.join("quickshellua"));
    let cache_dir =
        clean_opt(&pe.qsua_cache_dir).unwrap_or_else(|| xdg_cache.join("quickshellua"));

    ResolvedPaths {
        immutable,
        legacy_layout,
        shell_root,
        config_dir,
        state_dir,
        data_dir,
        cache_dir,
    }
}

impl ResolvedPaths {
    pub fn layout_label(&self) -> &'static str {
        if self.immutable {
            "immutable (nix/system)"
        } else {
            "legacy (mutable)"
        }
    }
}

pub fn resolve() -> ResolvedPaths {
    resolve_with(&PathEnv::from_process())
}

pub fn shell_root_dir() -> PathBuf {
    resolve().shell_root
}

pub fn config_dir() -> PathBuf {
    resolve().config_dir
}

pub fn state_dir() -> PathBuf {
    resolve().state_dir
}

pub fn layout_label() -> &'static str {
    resolve().layout_label()
}

/// Notification archive path: honors `QSUA_STATE_DIR` override when set, otherwise
/// uses `$XDG_STATE_HOME/quickshellua/notify_archive.json` so existing archives
/// stay intact across both legacy and immutable modes.
pub fn notify_archive_path() -> PathBuf {
    let pe = PathEnv::from_process();
    if let Some(explicit) = clean_opt(&pe.qsua_state_dir) {
        return explicit.join("notify_archive.json");
    }
    let home = clean_opt(&pe.home).unwrap_or_else(|| PathBuf::from("/tmp"));
    let xdg_state =
        clean_opt(&pe.xdg_state_home).unwrap_or_else(|| home.join(".local").join("state"));
    xdg_state.join("quickshellua").join("notify_archive.json")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn legacy_mutable_tree_keeps_shell_dir_for_config_and_state() {
        let tmp = env::temp_dir().join(format!("qsua-paths-legacy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        let shell = tmp.join(".config").join("quickshell");
        let bin_dir = shell.join("bin");
        fs::create_dir_all(&bin_dir).unwrap();
        fs::write(shell.join("shell.qml"), "// stub\n").unwrap();
        fs::write(shell.join("settings.json"), "{}\n").unwrap();

        let pe = PathEnv {
            home: Some(tmp.to_string_lossy().into_owned()),
            exe_path: Some(bin_dir.join("qsua")),
            ..Default::default()
        };
        let r = resolve_with(&pe);
        assert!(!r.immutable);
        assert!(r.legacy_layout);
        assert_eq!(r.layout_label(), "legacy (mutable)");
        assert_eq!(r.config_dir, shell);
        assert_eq!(r.state_dir, shell);
        assert_eq!(r.data_dir, tmp.join(".local/share/quickshellua"));
        assert_eq!(r.cache_dir, tmp.join(".cache/quickshellua"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn immutable_env_and_override_never_touch_legacy_quickshell_dir() {
        let pe = PathEnv {
            qsua_immutable: Some("1".into()),
            qsua_config_dir: Some("/tmp/qsua-imm-test/cfg".into()),
            home: Some("/home/tester".into()),
            exe_path: Some(PathBuf::from("/home/tester/.config/quickshell/bin/qsua")),
            ..Default::default()
        };
        let r = resolve_with(&pe);
        assert!(r.immutable);
        assert!(!r.legacy_layout);
        assert_eq!(r.layout_label(), "immutable (nix/system)");
        assert_eq!(r.config_dir, PathBuf::from("/tmp/qsua-imm-test/cfg"));
        assert_eq!(
            r.state_dir,
            PathBuf::from("/home/tester/.local/state/quickshellua")
        );
    }

    #[test]
    fn nix_store_and_usr_paths_auto_enable_immutable_xdg_layout() {
        for exe in [
            "/nix/store/abcd1234-qsua-2.9.0/bin/qsua",
            "/usr/bin/qsua",
        ] {
            let pe = PathEnv {
                home: Some("/home/nixuser".into()),
                xdg_config_home: Some("/home/nixuser/.config".into()),
                xdg_state_home: Some("/home/nixuser/.local/state".into()),
                exe_path: Some(PathBuf::from(exe)),
                ..Default::default()
            };
            let r = resolve_with(&pe);
            assert!(r.immutable, "expected immutable for {exe}");
            assert!(!r.legacy_layout);
            assert_eq!(r.layout_label(), "immutable (nix/system)");
            assert_eq!(r.config_dir, PathBuf::from("/home/nixuser/.config/quickshellua"));
            assert_eq!(
                r.state_dir,
                PathBuf::from("/home/nixuser/.local/state/quickshellua")
            );
        }
    }
}
