use serde::Serialize;
use std::collections::HashMap;
use zbus::blocking::Connection;
use zbus::zvariant::{OwnedObjectPath, OwnedValue};

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct BtDevice {
    pub path: String,
    pub dbus_path: String,
    pub mac: String,
    pub address: String,
    pub name: String,
    pub alias: String,
    pub icon: String,
    pub paired: bool,
    pub bonded: bool,
    pub connected: bool,
    pub trusted: bool,
    pub blocked: bool,
    pub battery_available: bool,
    pub battery: f64,
    pub battery_percent: Option<u8>,
    pub rssi: Option<i16>,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct BluetoothState {
    pub available: bool,
    pub has_adapter: bool,
    pub adapter_path: String,
    pub adapter_name: String,
    pub enabled: bool,
    pub blocked: bool,
    pub discovering: bool,
    pub discoverable: bool,
    pub devices: Vec<BtDevice>,
}

impl Default for BluetoothState {
    fn default() -> Self {
        Self {
            available: false,
            has_adapter: false,
            adapter_path: String::new(),
            adapter_name: String::new(),
            enabled: false,
            blocked: false,
            discovering: false,
            discoverable: false,
            devices: Vec::new(),
        }
    }
}

fn is_rfkill_bluetooth_blocked() -> bool {
    let Ok(rd) = std::fs::read_dir("/sys/class/rfkill") else {
        return false;
    };
    for entry in rd.flatten() {
        let dir = entry.path();
        let Ok(kind) = std::fs::read_to_string(dir.join("type")) else {
            continue;
        };
        if kind.trim() != "bluetooth" {
            continue;
        }
        let soft = std::fs::read_to_string(dir.join("soft"))
            .map(|s| s.trim() == "1")
            .unwrap_or(false);
        let hard = std::fs::read_to_string(dir.join("hard"))
            .map(|s| s.trim() == "1")
            .unwrap_or(false);
        if soft || hard {
            return true;
        }
    }
    false
}

type ManagedObjects = HashMap<OwnedObjectPath, HashMap<String, HashMap<String, OwnedValue>>>;

fn get_str(map: &HashMap<String, OwnedValue>, key: &str) -> String {
    map.get(key)
        .and_then(|v| String::try_from(v.clone()).ok())
        .unwrap_or_default()
}

fn get_bool(map: &HashMap<String, OwnedValue>, key: &str) -> bool {
    map.get(key)
        .and_then(|v| bool::try_from(v.clone()).ok())
        .unwrap_or(false)
}

fn get_u8(map: &HashMap<String, OwnedValue>, key: &str) -> Option<u8> {
    map.get(key).and_then(|v| u8::try_from(v.clone()).ok())
}

fn get_i16(map: &HashMap<String, OwnedValue>, key: &str) -> Option<i16> {
    map.get(key).and_then(|v| i16::try_from(v.clone()).ok())
}

fn fetch_objects(conn: &Connection) -> Result<ManagedObjects, String> {
    let reply = conn
        .call_method(
            Some("org.bluez"),
            "/",
            Some("org.freedesktop.DBus.ObjectManager"),
            "GetManagedObjects",
            &(),
        )
        .map_err(|e| e.to_string())?;
    reply
        .body()
        .deserialize::<ManagedObjects>()
        .map_err(|e| e.to_string())
}

pub fn read_state(conn: &Connection) -> BluetoothState {
    let Ok(objects) = fetch_objects(conn) else {
        return BluetoothState::default();
    };

    let mut state = BluetoothState {
        available: true,
        ..BluetoothState::default()
    };

    // Find default adapter (prefer hci0, else first Adapter1)
    let mut adapters: Vec<(String, &HashMap<String, OwnedValue>)> = objects
        .iter()
        .filter_map(|(path, ifaces)| {
            ifaces
                .get("org.bluez.Adapter1")
                .map(|props| (path.as_str().to_string(), props))
        })
        .collect();
    adapters.sort_by(|a, b| a.0.cmp(&b.0));

    if let Some((path, props)) = adapters.first() {
        state.has_adapter = true;
        state.adapter_path = path.clone();
        state.adapter_name = get_str(props, "Alias");
        if state.adapter_name.is_empty() {
            state.adapter_name = get_str(props, "Name");
        }
        state.enabled = get_bool(props, "Powered");
        state.blocked = !state.enabled && is_rfkill_bluetooth_blocked();
        state.discovering = get_bool(props, "Discovering");
        state.discoverable = get_bool(props, "Discoverable");
    }

    let adapter_prefix = if state.adapter_path.is_empty() {
        String::new()
    } else {
        format!("{}/", state.adapter_path)
    };

    let mut devices = Vec::new();
    for (path, ifaces) in &objects {
        let p = path.as_str();
        if !adapter_prefix.is_empty() && !p.starts_with(&adapter_prefix) {
            continue;
        }
        let Some(dev) = ifaces.get("org.bluez.Device1") else {
            continue;
        };
        let mac = get_str(dev, "Address");
        let alias = get_str(dev, "Alias");
        let raw_name = get_str(dev, "Name");
        let name = if !alias.is_empty() {
            alias.clone()
        } else {
            raw_name
        };
        if mac.is_empty() && name.is_empty() {
            continue;
        }
        let battery_percent = ifaces
            .get("org.bluez.Battery1")
            .and_then(|b| get_u8(b, "Percentage"));
        let paired = get_bool(dev, "Paired");
        let bonded = get_bool(dev, "Bonded") || paired;

        devices.push(BtDevice {
            path: p.to_string(),
            dbus_path: p.to_string(),
            mac: mac.clone(),
            address: mac,
            name,
            alias,
            icon: get_str(dev, "Icon"),
            paired,
            bonded,
            connected: get_bool(dev, "Connected"),
            trusted: get_bool(dev, "Trusted"),
            blocked: get_bool(dev, "Blocked"),
            battery_available: battery_percent.is_some(),
            battery: battery_percent.map(|v| v as f64 / 100.0).unwrap_or(0.0),
            battery_percent,
            rssi: get_i16(dev, "RSSI"),
        });
    }

    devices.sort_by(|a, b| {
        b.connected
            .cmp(&a.connected)
            .then_with(|| b.paired.cmp(&a.paired))
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });

    state.devices = devices;
    state
}

fn find_device_path(conn: &Connection, mac_or_path: &str) -> Result<(String, String), String> {
    let state = read_state(conn);
    if !state.has_adapter {
        return Err("no bluetooth adapter found".to_string());
    }
    let needle = mac_or_path.trim().to_uppercase();
    for d in &state.devices {
        if d.path == mac_or_path || d.mac.to_uppercase() == needle {
            return Ok((state.adapter_path, d.path.clone()));
        }
    }
    Err(format!("bluetooth device not found: {mac_or_path}"))
}

pub fn toggle(conn: &Connection, enabled: Option<bool>) -> Result<(), String> {
    let state = read_state(conn);
    if !state.has_adapter {
        return Err("no bluetooth adapter found".to_string());
    }
    let target = enabled.unwrap_or(!state.enabled);
    conn.call_method(
        Some("org.bluez"),
        state.adapter_path.as_str(),
        Some("org.freedesktop.DBus.Properties"),
        "Set",
        &("org.bluez.Adapter1", "Powered", zbus::zvariant::Value::from(target)),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn scan(conn: &Connection, enabled: Option<bool>) -> Result<(), String> {
    let state = read_state(conn);
    if !state.has_adapter {
        return Err("no bluetooth adapter found".to_string());
    }
    let target = enabled.unwrap_or(!state.discovering);
    let method = if target {
        "StartDiscovery"
    } else {
        "StopDiscovery"
    };
    conn.call_method(
        Some("org.bluez"),
        state.adapter_path.as_str(),
        Some("org.bluez.Adapter1"),
        method,
        &(),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn connect(conn: &Connection, mac_or_path: &str) -> Result<(), String> {
    let (_, dev_path) = find_device_path(conn, mac_or_path)?;
    conn.call_method(
        Some("org.bluez"),
        dev_path.as_str(),
        Some("org.bluez.Device1"),
        "Connect",
        &(),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn disconnect(conn: &Connection, mac_or_path: &str) -> Result<(), String> {
    let (_, dev_path) = find_device_path(conn, mac_or_path)?;
    conn.call_method(
        Some("org.bluez"),
        dev_path.as_str(),
        Some("org.bluez.Device1"),
        "Disconnect",
        &(),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn pair(conn: &Connection, mac_or_path: &str) -> Result<(), String> {
    let (_, dev_path) = find_device_path(conn, mac_or_path)?;
    conn.call_method(
        Some("org.bluez"),
        dev_path.as_str(),
        Some("org.bluez.Device1"),
        "Pair",
        &(),
    )
    .map_err(|e| e.to_string())?;
    // Auto-trust paired device so reconnects work smoothly
    let _ = conn.call_method(
        Some("org.bluez"),
        dev_path.as_str(),
        Some("org.freedesktop.DBus.Properties"),
        "Set",
        &("org.bluez.Device1", "Trusted", zbus::zvariant::Value::from(true)),
    );
    Ok(())
}

pub fn remove(conn: &Connection, mac_or_path: &str) -> Result<(), String> {
    let (adapter_path, dev_path) = find_device_path(conn, mac_or_path)?;
    let obj = zbus::zvariant::ObjectPath::try_from(dev_path.as_str()).map_err(|e| e.to_string())?;
    conn.call_method(
        Some("org.bluez"),
        adapter_path.as_str(),
        Some("org.bluez.Adapter1"),
        "RemoveDevice",
        &(obj,),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}
