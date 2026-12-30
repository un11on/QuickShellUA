//! Safe no-op fallback backend when no supported Wayland compositor IPC is detected.

use crate::{Action, Capabilities, CompEvent, CompositorBackend, Snapshot};
use serde_json::Value as JsonValue;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

#[derive(Debug, Default)]
pub struct GenericBackend;

impl GenericBackend {
    pub fn new() -> Self {
        Self
    }
}

impl CompositorBackend for GenericBackend {
    fn name(&self) -> &'static str {
        "generic"
    }

    fn capabilities(&self) -> Capabilities {
        Capabilities::default()
    }

    fn snapshot(&self) -> Result<Snapshot, String> {
        Ok(Snapshot {
            backend: "generic".to_string(),
            version: String::new(),
            config_mode: "none".to_string(),
            capabilities: Capabilities::default(),
            ..Snapshot::default()
        })
    }

    fn run_events(
        &self,
        stop: Arc<AtomicBool>,
        _on_event: Box<dyn Fn(CompEvent) + Send + Sync>,
    ) -> Result<(), String> {
        while !stop.load(Ordering::Relaxed) {
            thread::sleep(Duration::from_millis(500));
        }
        Ok(())
    }

    fn action(&self, _act: Action) -> Result<JsonValue, String> {
        Err("unsupported on generic".to_string())
    }

    fn raw(&self, _cmd: &str, _args: &JsonValue) -> Result<JsonValue, String> {
        Err("unsupported on generic".to_string())
    }
}
