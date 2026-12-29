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

#[derive(Debug, Clone, Default, Serialize, PartialEq)]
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

fn get_u32(map: &HashMap<String, OwnedValue>, key: &str) -> Option<u32> {
    map.get(key).and_then(|v| u32::try_from(v.clone()).ok())
}

fn get_f64(map: &HashMap<String, OwnedValue>, key: &str) -> Option<f64> {
    map.get(key).and_then(|v| f64::try_from(v.clone()).ok())
}

#[derive(Debug, Clone)]
pub struct UpowerPeripheral {
    pub native_path: String,
    pub serial: String,
    pub model: String,
    pub percentage: u8,
}

fn is_peripheral_upower_type(dev_type: u32) -> bool {
    // UPower DeviceType enum:
    // 5 = Mouse, 6 = Keyboard, 12 = GamingInput, 16 = Speakers,
    // 17 = Headphones, 18 = Headset, 19 = OtherAudio
    matches!(dev_type, 5 | 6 | 12 | 16 | 17 | 18 | 19)
}

fn normalize_id(s: &str) -> String {
    s.chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .map(|c| c.to_ascii_lowercase())
        .collect()
}

fn read_upower_peripherals(conn: &Connection) -> Vec<UpowerPeripheral> {
    let Ok(reply) = conn.call_method(
        Some("org.freedesktop.UPower"),
        "/org/freedesktop/UPower",
        Some("org.freedesktop.UPower"),
        "EnumerateDevices",
        &(),
    ) else {
        return Vec::new();
    };
    let Ok(paths) = reply.body().deserialize::<Vec<OwnedObjectPath>>() else {
        return Vec::new();
    };

    let mut out = Vec::new();
    for path in paths {
        let p = path.as_str();
        if p.contains("/battery_BAT") || p.contains("/line_power_") || p.ends_with("/DisplayDevice") {
            continue;
        }
        let Ok(props_reply) = conn.call_method(
            Some("org.freedesktop.UPower"),
            p,
            Some("org.freedesktop.DBus.Properties"),
            "GetAll",
            &("org.freedesktop.UPower.Device",),
        ) else {
            continue;
        };
        let Ok(props) = props_reply
            .body()
            .deserialize::<HashMap<String, OwnedValue>>()
        else {
            continue;
        };
        if get_bool(&props, "PowerSupply") {
            continue;
        }
        let dev_type = get_u32(&props, "Type").unwrap_or(0);
        if !is_peripheral_upower_type(dev_type) {
            continue;
        }
        let Some(pct_f) = get_f64(&props, "Percentage") else {
            continue;
        };
        if !pct_f.is_finite() || pct_f < 0.0 {
            continue;
        }
        // UPower may report 0% for absent/unreadable devices when State == 0 (Unknown) and !IsPresent
        let is_present = props
            .get("IsPresent")
            .and_then(|v| bool::try_from(v.clone()).ok())
            .unwrap_or(true);
        if !is_present && pct_f <= 0.0 {
            continue;
        }
        let percentage = pct_f.round().clamp(0.0, 100.0) as u8;
        out.push(UpowerPeripheral {
            native_path: get_str(&props, "NativePath"),
            serial: get_str(&props, "Serial"),
            model: get_str(&props, "Model"),
            percentage,
        });
    }
    out
}

pub fn merge_upower_batteries(devices: &mut [BtDevice], upower: &[UpowerPeripheral]) {
    if upower.is_empty() {
        return;
    }
    let mut used = vec![false; upower.len()];
    for dev in devices.iter_mut() {
        if dev.battery_percent.is_some() {
            continue;
        }
        let dev_mac_norm = normalize_id(&dev.mac);
        let dev_name_l = dev.name.trim().to_lowercase();
        let dev_alias_l = dev.alias.trim().to_lowercase();

        let matched_idx = upower.iter().enumerate().find_map(|(idx, u)| {
            if used[idx] {
                return None;
            }
            // 1. Exact BlueZ object path or MAC inside NativePath
            if !u.native_path.is_empty() {
                if !dev.path.is_empty() && u.native_path.contains(&dev.path) {
                    return Some(idx);
                }
                if dev_mac_norm.len() == 12 && normalize_id(&u.native_path).contains(&dev_mac_norm) {
                    return Some(idx);
                }
            }
            // 2. Serial == MAC address
            if dev_mac_norm.len() == 12 && !u.serial.is_empty() && normalize_id(&u.serial) == dev_mac_norm {
                return Some(idx);
            }
            // 3. Model == Name or Alias (only for connected devices to avoid stale name collisions)
            if dev.connected && !u.model.is_empty() {
                let model_l = u.model.trim().to_lowercase();
                if (!dev_name_l.is_empty() && model_l == dev_name_l)
                    || (!dev_alias_l.is_empty() && model_l == dev_alias_l)
                {
                    return Some(idx);
                }
            }
            None
        });

        if let Some(idx) = matched_idx {
            used[idx] = true;
            let pct = upower[idx].percentage;
            dev.battery_percent = Some(pct);
            dev.battery_available = true;
            dev.battery = pct as f64 / 100.0;
        }
    }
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

    let upower = read_upower_peripherals(conn);
    merge_upower_batteries(&mut devices, &upower);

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

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_dev(path: &str, mac: &str, name: &str, connected: bool, bat: Option<u8>) -> BtDevice {
        BtDevice {
            path: path.to_string(),
            dbus_path: path.to_string(),
            mac: mac.to_string(),
            address: mac.to_string(),
            name: name.to_string(),
            alias: name.to_string(),
            icon: "audio-headset".to_string(),
            paired: true,
            bonded: true,
            connected,
            trusted: true,
            blocked: false,
            battery_available: bat.is_some(),
            battery: bat.map(|v| v as f64 / 100.0).unwrap_or(0.0),
            battery_percent: bat,
            rssi: None,
        }
    }

    #[test]
    fn merges_upower_by_native_path_serial_and_model_without_duplicates() {
        let mut devs = vec![
            mk_dev("/org/bluez/hci0/dev_00_11_22_33_44_55", "00:11:22:33:44:55", "Studio BT Headset", true, None),
            mk_dev("/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF", "AA:BB:CC:DD:EE:FF", "MX Master 3S", true, Some(88)),
            mk_dev("/org/bluez/hci0/dev_11_22_33_44_55_66", "11:22:33:44:55:66", "DualSense Wireless Controller", true, None),
        ];
        let upower = vec![
            UpowerPeripheral {
                native_path: "/org/bluez/hci0/dev_00_11_22_33_44_55".to_string(),
                serial: "00:11:22:33:44:55".to_string(),
                model: "Studio BT Headset".to_string(),
                percentage: 50,
            },
            UpowerPeripheral {
                native_path: "/sys/devices/hid0".to_string(),
                serial: "aa-bb-cc-dd-ee-ff".to_string(),
                model: "MX Master 3S".to_string(),
                percentage: 12, // Should NOT override BlueZ Battery1 (88%)
            },
            UpowerPeripheral {
                native_path: "/sys/devices/hid1".to_string(),
                serial: "".to_string(),
                model: "DualSense Wireless Controller".to_string(),
                percentage: 14,
            },
        ];

        merge_upower_batteries(&mut devs, &upower);
        assert_eq!(devs[0].battery_percent, Some(50));
        assert!(devs[0].battery_available);
        assert_eq!(devs[1].battery_percent, Some(88));
        assert_eq!(devs[2].battery_percent, Some(14));
        assert!(devs[2].battery_available);
    }
}
