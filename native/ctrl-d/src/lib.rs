mod bluetooth;
mod brightness;
pub mod bt_agent;
pub mod ctm;
pub mod ddc;
pub mod dpms;
mod power;
mod wifi;

use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;
use std::io::{self, BufRead, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::Duration;
use zbus::blocking::Connection;

#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
#[allow(clippy::large_enum_variant)]
enum OutEvent {
    Snapshot {
        wifi: wifi::WifiState,
        bluetooth: bluetooth::BluetoothState,
        power: power::PowerState,
        brightness: brightness::BrightnessState,
        night_light: ctm::NightLightState,
    },
    Wifi {
        data: wifi::WifiState,
    },
    Bluetooth {
        data: bluetooth::BluetoothState,
    },
    Power {
        data: power::PowerState,
    },
    Brightness {
        data: brightness::BrightnessState,
    },
    #[serde(rename = "externalDisplays")]
    ExternalDisplays {
        displays: Vec<ddc::DdcDisplay>,
        status: &'static str,
        #[serde(rename = "permissionHint", skip_serializing_if = "Option::is_none")]
        permission_hint: Option<String>,
    },
    NightLight {
        data: ctm::NightLightState,
    },
    #[serde(rename = "bt.pair_request")]
    BtPairRequest {
        #[serde(flatten)]
        data: bt_agent::PairRequestEvent,
    },
    #[serde(rename = "bt.pair_cancel")]
    BtPairCancel {
        #[serde(rename = "requestId")]
        request_id: String,
    },
    System {
        event: &'static str,
        sleeping: bool,
    },
    Reply {
        id: JsonValue,
        ok: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        data: Option<JsonValue>,
        #[serde(skip_serializing_if = "Option::is_none")]
        error: Option<String>,
    },
}

#[derive(Debug, Deserialize)]
struct InCommand {
    #[serde(default)]
    id: JsonValue,
    cmd: String,
    #[serde(default)]
    args: JsonValue,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Subsystem {
    Wifi,
    Bluetooth,
    Power,
}

#[derive(Clone)]
struct Emitter {
    sink: Arc<dyn Fn(String) + Send + Sync>,
}

impl Emitter {
    fn new() -> Self {
        let out = Arc::new(Mutex::new(io::BufWriter::new(io::stdout())));
        Self {
            sink: Arc::new(move |line: String| {
                if let Ok(mut w) = out.lock() {
                    let _ = w.write_all(line.as_bytes());
                    let _ = w.write_all(b"\n");
                    let _ = w.flush();
                }
            }),
        }
    }

    fn with_sink(sink: Arc<dyn Fn(String) + Send + Sync>) -> Self {
        Self { sink }
    }

    fn emit(&self, ev: &OutEvent) {
        if let Ok(line) = serde_json::to_string(ev) {
            (self.sink)(line);
        }
    }
}

fn spawn_dbus_watcher(tx: mpsc::Sender<Subsystem>, emitter: Emitter) {
    thread::spawn(move || {
        let Ok(conn) = Connection::system() else {
            return;
        };

        let rules = [
            "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'",
            "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager.Device.Wireless'",
            "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager.Device',member='StateChanged'",
            "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager.Settings'",
            "type='signal',sender='org.bluez',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'",
            "type='signal',sender='org.bluez',interface='org.bluez.ObjectManager'",
            "type='signal',sender='org.bluez',interface='org.freedesktop.DBus.ObjectManager'",
            "type='signal',sender='org.freedesktop.UPower',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'",
            "type='signal',sender='org.freedesktop.UPower',interface='org.freedesktop.UPower',member='DeviceAdded'",
            "type='signal',sender='org.freedesktop.UPower',interface='org.freedesktop.UPower',member='DeviceRemoved'",
            "type='signal',interface='org.freedesktop.DBus.Properties',path='/org/freedesktop/UPower/PowerProfiles',member='PropertiesChanged'",
            "type='signal',interface='org.freedesktop.DBus.Properties',path='/net/hadess/PowerProfiles',member='PropertiesChanged'",
            "type='signal',interface='org.freedesktop.login1.Manager',path='/org/freedesktop/login1',member='PrepareForSleep'",
        ];

        for rule in rules {
            let _ = conn.call_method(
                Some("org.freedesktop.DBus"),
                "/org/freedesktop/DBus",
                Some("org.freedesktop.DBus"),
                "AddMatch",
                &(rule,),
            );
        }

        let iter = zbus::blocking::MessageIterator::from(&conn);
        for msg_res in iter {
            let Ok(msg) = msg_res else {
                continue;
            };
            let header = msg.header();
            let path = header.path().map(|p| p.as_str()).unwrap_or("");
            let iface = header.interface().map(|i| i.as_str()).unwrap_or("");
            let member = header.member().map(|m| m.as_str()).unwrap_or("");

            if iface == "org.freedesktop.login1.Manager" && member == "PrepareForSleep" {
                if let Ok(sleeping) = msg.body().deserialize::<bool>() {
                    emitter.emit(&OutEvent::System {
                        event: "prepareForSleep",
                        sleeping,
                    });
                }
                continue;
            }

            if path.starts_with("/org/freedesktop/NetworkManager")
                || iface.starts_with("org.freedesktop.NetworkManager")
            {
                let _ = tx.send(Subsystem::Wifi);
            } else if path.starts_with("/org/bluez") || iface.starts_with("org.bluez") {
                let _ = tx.send(Subsystem::Bluetooth);
            } else if path.starts_with("/org/freedesktop/UPower/devices/")
                || (iface == "org.freedesktop.UPower"
                    && (member == "DeviceAdded" || member == "DeviceRemoved"))
            {
                if !path.contains("/battery_BAT")
                    && !path.contains("/line_power_")
                    && !path.ends_with("/DisplayDevice")
                {
                    let _ = tx.send(Subsystem::Bluetooth);
                }
            } else if path.contains("PowerProfiles") || iface.contains("PowerProfiles") {
                let _ = tx.send(Subsystem::Power);
            }
        }
    });
}

fn spawn_debouncer(rx: mpsc::Receiver<Subsystem>, emitter: Emitter) {
    thread::spawn(move || {
        let Ok(conn) = Connection::system() else {
            return;
        };
        let mut last_wifi = wifi::read_state(&conn);
        let mut last_bt = bluetooth::read_state(&conn);
        let mut last_power = power::read_state(&conn);

        while let Ok(first) = rx.recv() {
            let mut dirty_wifi = first == Subsystem::Wifi;
            let mut dirty_bt = first == Subsystem::Bluetooth;
            let mut dirty_power = first == Subsystem::Power;

            // Coalesce bursty D-Bus signals over 110ms
            let deadline = std::time::Instant::now() + Duration::from_millis(110);
            loop {
                let rem = deadline.saturating_duration_since(std::time::Instant::now());
                if rem.is_zero() {
                    break;
                }
                match rx.recv_timeout(rem) {
                    Ok(Subsystem::Wifi) => dirty_wifi = true,
                    Ok(Subsystem::Bluetooth) => dirty_bt = true,
                    Ok(Subsystem::Power) => dirty_power = true,
                    Err(mpsc::RecvTimeoutError::Timeout) => break,
                    Err(mpsc::RecvTimeoutError::Disconnected) => return,
                }
            }

            if dirty_wifi {
                let st = wifi::read_state(&conn);
                if st != last_wifi {
                    last_wifi = st.clone();
                    emitter.emit(&OutEvent::Wifi { data: st });
                }
            }
            if dirty_bt {
                let st = bluetooth::read_state(&conn);
                if st != last_bt {
                    last_bt = st.clone();
                    emitter.emit(&OutEvent::Bluetooth { data: st });
                }
            }
            if dirty_power {
                let st = power::read_state(&conn);
                if st != last_power {
                    last_power = st.clone();
                    emitter.emit(&OutEvent::Power { data: st });
                }
            }
        }
    });
}

fn handle_command(
    conn: Option<&Connection>,
    emitter: &Emitter,
    nl: &ctm::NightLightController,
    bt_hub: &bt_agent::BtAgentHub,
    cmd: InCommand,
) {
    let args = &cmd.args;
    let res: Result<Option<JsonValue>, String> = match cmd.cmd.as_str() {
        "snapshot" => {
            let w = conn.map(wifi::read_state).unwrap_or_default();
            let b = conn.map(bluetooth::read_state).unwrap_or_default();
            let p = conn.map(power::read_state).unwrap_or_default();
            let br = brightness::read_state(None);
            let nl_st = nl.get();
            emitter.emit(&OutEvent::Snapshot {
                wifi: w,
                bluetooth: b,
                power: p,
                brightness: br,
                night_light: nl_st,
            });
            Ok(None)
        }
        "nightlight.get" => {
            let st = nl.get();
            Ok(serde_json::to_value(st).ok())
        }
        "nightlight.set" => {
            let patch = ctm::NightLightPatch {
                enabled: args.get("enabled").and_then(|v| v.as_bool()),
                temperature: args
                    .get("temperature")
                    .and_then(|v| v.as_u64())
                    .map(|v| v as u32),
                gamma: args.get("gamma").and_then(|v| v.as_f64()),
                schedule_enabled: args.get("scheduleEnabled").and_then(|v| v.as_bool()),
                start_hour: args
                    .get("startHour")
                    .and_then(|v| v.as_u64())
                    .map(|v| v as u32),
                start_minute: args
                    .get("startMinute")
                    .and_then(|v| v.as_u64())
                    .map(|v| v as u32),
                end_hour: args
                    .get("endHour")
                    .and_then(|v| v.as_u64())
                    .map(|v| v as u32),
                end_minute: args
                    .get("endMinute")
                    .and_then(|v| v.as_u64())
                    .map(|v| v as u32),
                pause_on_fullscreen: args.get("pauseOnFullscreen").and_then(|v| v.as_bool()),
                fullscreen_active: args.get("fullscreenActive").and_then(|v| v.as_bool()),
            };
            nl.set(patch).map(|st| serde_json::to_value(st).ok())
        }
        "dpms.status" => {
            let st = dpms::get_status();
            Ok(serde_json::to_value(st).ok())
        }
        "dpms.set" => {
            let on = args.get("on").and_then(|v| v.as_bool()).unwrap_or(true);
            let output = args.get("output").and_then(|v| v.as_str());
            dpms::set_dpms(on, output).map(|st| serde_json::to_value(st).ok())
        }
        "brightness.list" | "brightness.refresh_ddc" => {
            let internal = brightness::read_state(None);
            let external = ddc::list_displays();
            emitter.emit(&OutEvent::ExternalDisplays {
                displays: external.displays.clone(),
                status: external.status,
                permission_hint: external.permission_hint.clone(),
            });
            Ok(Some(serde_json::json!({
                "internal": internal,
                "external": external.displays,
                "status": external.status,
                "permissionHint": external.permission_hint,
            })))
        }
        "bt.pair_reply" => {
            let req_id = args
                .get("requestId")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let accept = args.get("accept").and_then(|v| v.as_bool()).unwrap_or(false);
            let pin = args
                .get("pin")
                .and_then(|v| v.as_str())
                .map(str::to_string);
            let passkey = args
                .get("passkey")
                .and_then(|v| v.as_u64())
                .map(|v| v as u32);
            bt_hub
                .reply(
                    req_id,
                    bt_agent::PairReply {
                        accept,
                        pin,
                        passkey,
                    },
                )
                .map(|_| None)
        }
        "wifi.toggle" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let enabled = args.get("enabled").and_then(|v| v.as_bool());
            let r = wifi::toggle(c, enabled);
            if r.is_ok() {
                emitter.emit(&OutEvent::Wifi {
                    data: wifi::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "wifi.scan" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            wifi::scan(c).map(|_| None)
        }
        "wifi.connect" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let ssid = args.get("ssid").and_then(|v| v.as_str()).unwrap_or("");
            let password = args.get("password").and_then(|v| v.as_str());
            let r = wifi::connect(c, ssid, password);
            if r.is_ok() {
                emitter.emit(&OutEvent::Wifi {
                    data: wifi::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "wifi.disconnect" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let r = wifi::disconnect(c);
            if r.is_ok() {
                emitter.emit(&OutEvent::Wifi {
                    data: wifi::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "wifi.forget" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let ssid = args.get("ssid").and_then(|v| v.as_str()).unwrap_or("");
            let r = wifi::forget(c, ssid);
            if r.is_ok() {
                emitter.emit(&OutEvent::Wifi {
                    data: wifi::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "bt.toggle" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let enabled = args.get("enabled").and_then(|v| v.as_bool());
            let r = bluetooth::toggle(c, enabled);
            if r.is_ok() {
                emitter.emit(&OutEvent::Bluetooth {
                    data: bluetooth::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "bt.scan" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let enabled = args.get("enabled").and_then(|v| v.as_bool());
            let r = bluetooth::scan(c, enabled);
            if r.is_ok() {
                emitter.emit(&OutEvent::Bluetooth {
                    data: bluetooth::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "bt.connect" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let mac = args.get("mac").and_then(|v| v.as_str()).unwrap_or("");
            let r = bluetooth::connect(c, mac);
            if r.is_ok() {
                emitter.emit(&OutEvent::Bluetooth {
                    data: bluetooth::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "bt.disconnect" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let mac = args.get("mac").and_then(|v| v.as_str()).unwrap_or("");
            let r = bluetooth::disconnect(c, mac);
            if r.is_ok() {
                emitter.emit(&OutEvent::Bluetooth {
                    data: bluetooth::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "bt.pair" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let mac = args.get("mac").and_then(|v| v.as_str()).unwrap_or("");
            let r = bluetooth::pair(c, mac);
            if r.is_ok() {
                emitter.emit(&OutEvent::Bluetooth {
                    data: bluetooth::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "bt.remove" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let mac = args.get("mac").and_then(|v| v.as_str()).unwrap_or("");
            let r = bluetooth::remove(c, mac);
            if r.is_ok() {
                emitter.emit(&OutEvent::Bluetooth {
                    data: bluetooth::read_state(c),
                });
            }
            r.map(|_| None)
        }
        "power.set" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let profile = args.get("profile").and_then(|v| v.as_str()).unwrap_or("");
            match power::set_profile(c, profile) {
                Ok(st) => {
                    emitter.emit(&OutEvent::Power { data: st });
                    Ok(None)
                }
                Err(e) => Err(e),
            }
        }
        "brightness.set" => {
            let dev = args.get("device").and_then(|v| v.as_str());
            let bus = args
                .get("bus")
                .and_then(|v| v.as_u64())
                .map(|v| v as u32)
                .or_else(|| {
                    dev.and_then(|d| d.strip_prefix("ddc:i2c-"))
                        .and_then(|n| n.parse::<u32>().ok())
                });
            if let Some(b) = bus {
                if let Some(cval) = args.get("contrast").and_then(|v| v.as_u64()) {
                    ddc::set_vcp(b, ddc::VCP_CONTRAST, cval.min(100) as u16)
                        .map(|_| Some(serde_json::json!({ "bus": b, "contrast": cval.min(100) })))
                } else {
                    let pct = args
                        .get("percent")
                        .and_then(|v| v.as_f64())
                        .or_else(|| args.get("value").and_then(|v| v.as_f64()).map(|v| v * 100.0))
                        .unwrap_or(50.0)
                        .round()
                        .clamp(0.0, 100.0) as u32;
                    let applied = ddc::enqueue_brightness_percent(b, pct);
                    let cached = ddc::cached_displays();
                    emitter.emit(&OutEvent::ExternalDisplays {
                        displays: cached.displays,
                        status: cached.status,
                        permission_hint: cached.permission_hint,
                    });
                    Ok(Some(serde_json::json!({ "bus": b, "percent": applied })))
                }
            } else {
                let percent = args.get("percent").and_then(|v| v.as_f64());
                let value = args.get("value").and_then(|v| v.as_f64());
                let delta = args.get("delta").and_then(|v| v.as_f64());
                let apply_all = args.get("all").and_then(|v| v.as_bool()).unwrap_or(false);
                let res = brightness::set_brightness(conn, dev, percent, value, delta);
                if apply_all {
                    let target_pct = res
                        .as_ref()
                        .ok()
                        .map(|s| s.percent)
                        .or_else(|| percent.map(|p| p.round().clamp(0.0, 100.0) as u32))
                        .or_else(|| value.map(|v| (v * 100.0).round().clamp(0.0, 100.0) as u32));
                    if let Some(p) = target_pct {
                        if ddc::enqueue_brightness_all(p) > 0 {
                            let cached = ddc::cached_displays();
                            emitter.emit(&OutEvent::ExternalDisplays {
                                displays: cached.displays,
                                status: cached.status,
                                permission_hint: cached.permission_hint,
                            });
                        }
                    }
                }
                match res {
                    Ok(st) => {
                        emitter.emit(&OutEvent::Brightness { data: st });
                        Ok(None)
                    }
                    Err(e) => Err(e),
                }
            }
        }
        "system.power" => {
            let Some(c) = conn else {
                return reply_err(emitter, cmd.id, "system D-Bus unavailable");
            };
            let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("");
            let method = match action {
                "suspend" => "Suspend",
                "reboot" => "Reboot",
                "poweroff" => "PowerOff",
                other => return reply_err(emitter, cmd.id, &format!("unsupported power action: {other}")),
            };
            c.call_method(
                Some("org.freedesktop.login1"),
                "/org/freedesktop/login1",
                Some("org.freedesktop.login1.Manager"),
                method,
                &(false,),
            )
            .map(|_| None)
            .map_err(|e| format!("logind {method} failed: {e}"))
        }
        "notify.send" => {
            let app_name = args.get("appName").and_then(|v| v.as_str()).unwrap_or("QuickShellUA");
            let icon = args.get("icon").and_then(|v| v.as_str()).unwrap_or("");
            let summary = args.get("summary").and_then(|v| v.as_str()).unwrap_or("");
            let body = args.get("body").and_then(|v| v.as_str()).unwrap_or("");
            let timeout_ms = args.get("timeoutMs").and_then(|v| v.as_i64()).unwrap_or(5000) as i32;
            let session = Connection::session()
                .map_err(|e| format!("session D-Bus unavailable: {e}"));
            match session {
                Ok(sc) => {
                    let actions: Vec<&str> = Vec::new();
                    let hints: std::collections::HashMap<&str, zbus::zvariant::Value<'_>> =
                        std::collections::HashMap::new();
                    sc.call_method(
                        Some("org.freedesktop.Notifications"),
                        "/org/freedesktop/Notifications",
                        Some("org.freedesktop.Notifications"),
                        "Notify",
                        &(app_name, 0u32, icon, summary, body, actions, hints, timeout_ms),
                    )
                    .map(|_| None)
                    .map_err(|e| format!("Notify D-Bus call failed: {e}"))
                }
                Err(e) => Err(e),
            }
        }
        other => Err(format!("unknown command: {other}")),
    };

    match res {
        Ok(data) => emitter.emit(&OutEvent::Reply {
            id: cmd.id,
            ok: true,
            data,
            error: None,
        }),
        Err(e) => reply_err(emitter, cmd.id, &e),
    }
}

fn reply_err(emitter: &Emitter, id: JsonValue, msg: &str) {
    emitter.emit(&OutEvent::Reply {
        id,
        ok: false,
        data: None,
        error: Some(msg.to_string()),
    });
}

pub fn run(_args: &[String]) -> i32 {
    let (tx, rx) = mpsc::channel::<String>();
    thread::spawn(move || {
        let stdin = io::stdin();
        for line_res in stdin.lock().lines() {
            let Ok(line) = line_res else { break };
            if tx.send(line).is_err() {
                break;
            }
        }
    });
    let shutdown = Arc::new(AtomicBool::new(false));
    run_core(Emitter::new(), rx, shutdown);
    std::process::exit(0);
}

pub fn run_embedded(
    rx: mpsc::Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    run_core(Emitter::with_sink(emit), rx, shutdown);
}

fn run_core(emitter: Emitter, rx: mpsc::Receiver<String>, shutdown: Arc<AtomicBool>) {
    let conn = Connection::system().ok();

    let nl_emitter = emitter.clone();
    let nl = ctm::NightLightController::start(move |st| {
        nl_emitter.emit(&OutEvent::NightLight { data: st });
    });

    let bt_req_em = emitter.clone();
    let bt_can_em = emitter.clone();
    let bt_hub = bt_agent::start(
        Arc::new(move |ev| {
            bt_req_em.emit(&OutEvent::BtPairRequest { data: ev });
        }),
        Arc::new(move |req_id| {
            bt_can_em.emit(&OutEvent::BtPairCancel { request_id: req_id });
        }),
    );

    // 1. Emit initial full snapshot immediately
    let snap = OutEvent::Snapshot {
        wifi: conn.as_ref().map(wifi::read_state).unwrap_or_default(),
        bluetooth: conn.as_ref().map(bluetooth::read_state).unwrap_or_default(),
        power: conn.as_ref().map(power::read_state).unwrap_or_default(),
        brightness: brightness::read_state(None),
        night_light: nl.get(),
    };
    emitter.emit(&snap);

    // 1b. One-shot background DDC/CI scan at startup (never blocks Snapshot, 0% idle polling)
    {
        let ddc_em = emitter.clone();
        thread::spawn(move || {
            let ext = ddc::list_displays();
            ddc_em.emit(&OutEvent::ExternalDisplays {
                displays: ext.displays,
                status: ext.status,
                permission_hint: ext.permission_hint,
            });
        });
    }

    // 2. Start D-Bus signal watcher + debouncer
    let (tx, sub_rx) = mpsc::channel();
    spawn_dbus_watcher(tx, emitter.clone());
    spawn_debouncer(sub_rx, emitter.clone());

    // 3. Start kernel inotify watcher for backlight (0% CPU idle)
    let br_emitter = emitter.clone();
    thread::spawn(move || {
        brightness::watch_loop(move |st| {
            br_emitter.emit(&OutEvent::Brightness { data: st });
        });
    });

    // 4. Read NDJSON commands; return cleanly on channel close or shutdown
    for line in rx {
        if shutdown.load(Ordering::Relaxed) {
            break;
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        match serde_json::from_str::<InCommand>(trimmed) {
            Ok(cmd) => {
                let is_slow = matches!(
                    cmd.cmd.as_str(),
                    "wifi.connect"
                        | "wifi.disconnect"
                        | "bt.connect"
                        | "bt.disconnect"
                        | "bt.pair"
                        | "brightness.list"
                        | "dpms.set"
                        | "dpms.status"
                );
                if is_slow {
                    let em = emitter.clone();
                    let nl_c = nl.clone();
                    let bt_c = bt_hub.clone();
                    thread::spawn(move || {
                        let c = Connection::system().ok();
                        handle_command(c.as_ref(), &em, &nl_c, &bt_c, cmd);
                    });
                } else {
                    handle_command(conn.as_ref(), &emitter, &nl, &bt_hub, cmd);
                }
            }
            Err(e) => {
                reply_err(&emitter, JsonValue::Null, &format!("invalid json: {e}"));
            }
        }
    }
}
