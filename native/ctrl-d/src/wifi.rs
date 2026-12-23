use serde::Serialize;
use std::collections::{HashMap, HashSet};
use zbus::blocking::Connection;
use zbus::zvariant::{ObjectPath, OwnedObjectPath, OwnedValue, Value};

const NM_DEST: &str = "org.freedesktop.NetworkManager";
const NM_PATH: &str = "/org/freedesktop/NetworkManager";
const NM_IFACE: &str = "org.freedesktop.NetworkManager";
const NM_DEV_IFACE: &str = "org.freedesktop.NetworkManager.Device";
const NM_WIFI_IFACE: &str = "org.freedesktop.NetworkManager.Device.Wireless";
const NM_AP_IFACE: &str = "org.freedesktop.NetworkManager.AccessPoint";
const NM_SETTINGS_PATH: &str = "/org/freedesktop/NetworkManager/Settings";
const NM_SETTINGS_IFACE: &str = "org.freedesktop.NetworkManager.Settings";
const NM_CONN_IFACE: &str = "org.freedesktop.NetworkManager.Settings.Connection";
const NM_IP4_IFACE: &str = "org.freedesktop.NetworkManager.IP4Config";
const PROPS_IFACE: &str = "org.freedesktop.DBus.Properties";

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct WifiNetwork {
    pub ssid: String,
    pub signal: u8,
    pub security: String,
    pub open: bool,
    pub in_use: bool,
    pub known: bool,
    pub hidden: bool,
    pub ap_path: String,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct WifiState {
    pub available: bool,
    pub has_adapter: bool,
    pub wifi_on: bool,
    pub device: String,
    pub device_path: String,
    pub active_ssid: String,
    pub connected_ssid: String,
    pub connected_signal: u8,
    pub ip_address: String,
    pub connection_type: String,
    pub saved_names: Vec<String>,
    pub networks: Vec<WifiNetwork>,
}

impl Default for WifiState {
    fn default() -> Self {
        Self {
            available: false,
            has_adapter: false,
            wifi_on: false,
            device: String::new(),
            device_path: String::new(),
            active_ssid: String::new(),
            connected_ssid: String::new(),
            connected_signal: 0,
            ip_address: String::new(),
            connection_type: String::new(),
            saved_names: Vec::new(),
            networks: Vec::new(),
        }
    }
}

fn get_prop<T>(conn: &Connection, path: &str, iface: &str, prop: &str) -> Option<T>
where
    T: TryFrom<OwnedValue>,
{
    let reply = conn
        .call_method(Some(NM_DEST), path, Some(PROPS_IFACE), "Get", &(iface, prop))
        .ok()?;
    let val = reply.body().deserialize::<OwnedValue>().ok()?;
    T::try_from(val).ok()
}

fn get_all_props(conn: &Connection, path: &str, iface: &str) -> HashMap<String, OwnedValue> {
    conn.call_method(Some(NM_DEST), path, Some(PROPS_IFACE), "GetAll", &(iface,))
        .ok()
        .and_then(|r| r.body().deserialize::<HashMap<String, OwnedValue>>().ok())
        .unwrap_or_default()
}

fn find_wifi_device(conn: &Connection) -> Option<(String, String, u32, String)> {
    let reply = conn
        .call_method(Some(NM_DEST), NM_PATH, Some(NM_IFACE), "GetDevices", &())
        .ok()?;
    let devices = reply.body().deserialize::<Vec<OwnedObjectPath>>().ok()?;
    for dev in devices {
        let p = dev.as_str();
        let props = get_all_props(conn, p, NM_DEV_IFACE);
        let dev_type = props
            .get("DeviceType")
            .and_then(|v| u32::try_from(v.clone()).ok())
            .unwrap_or(0);
        if dev_type == 2 {
            // NM_DEVICE_TYPE_WIFI = 2
            let iface = props
                .get("Interface")
                .and_then(|v| String::try_from(v.clone()).ok())
                .unwrap_or_default();
            let state = props
                .get("State")
                .and_then(|v| u32::try_from(v.clone()).ok())
                .unwrap_or(0);
            let ip4_path = props
                .get("Ip4Config")
                .and_then(|v| OwnedObjectPath::try_from(v.clone()).ok())
                .map(|o| o.as_str().to_string())
                .unwrap_or_default();
            return Some((p.to_string(), iface, state, ip4_path));
        }
    }
    None
}

fn read_ip4_address(conn: &Connection, ip4_path: &str) -> String {
    if ip4_path.is_empty() || ip4_path == "/" {
        return String::new();
    }
    let Some(val) = get_prop::<OwnedValue>(conn, ip4_path, NM_IP4_IFACE, "AddressData") else {
        return String::new();
    };
    let Ok(list) = Vec::<HashMap<String, OwnedValue>>::try_from(val) else {
        return String::new();
    };
    for entry in list {
        if let Some(addr) = entry
            .get("address")
            .and_then(|v| String::try_from(v.clone()).ok())
        {
            if !addr.is_empty() {
                return addr;
            }
        }
    }
    String::new()
}

/// Returns map of SSID -> saved connection object path.
fn list_saved_wifi_connections(conn: &Connection) -> HashMap<String, String> {
    let mut map = HashMap::new();
    let Ok(reply) = conn.call_method(
        Some(NM_DEST),
        NM_SETTINGS_PATH,
        Some(NM_SETTINGS_IFACE),
        "ListConnections",
        &(),
    ) else {
        return map;
    };
    let Ok(paths) = reply.body().deserialize::<Vec<OwnedObjectPath>>() else {
        return map;
    };
    for cpath in paths {
        let Ok(sreply) = conn.call_method(
            Some(NM_DEST),
            cpath.as_str(),
            Some(NM_CONN_IFACE),
            "GetSettings",
            &(),
        ) else {
            continue;
        };
        let Ok(settings) =
            sreply
                .body()
                .deserialize::<HashMap<String, HashMap<String, OwnedValue>>>()
        else {
            continue;
        };
        let is_wifi = settings
            .get("connection")
            .and_then(|c| c.get("type"))
            .and_then(|v| String::try_from(v.clone()).ok())
            .map(|t| t == "802-11-wireless")
            .unwrap_or(false);
        if !is_wifi {
            continue;
        }
        let ssid_bytes = settings
            .get("802-11-wireless")
            .and_then(|w| w.get("ssid"))
            .and_then(|v| Vec::<u8>::try_from(v.clone()).ok());
        let ssid = ssid_bytes
            .map(|b| String::from_utf8_lossy(&b).trim().to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| {
                settings
                    .get("connection")
                    .and_then(|c| c.get("id"))
                    .and_then(|v| String::try_from(v.clone()).ok())
            });
        if let Some(s) = ssid {
            map.entry(s).or_insert_with(|| cpath.as_str().to_string());
        }
    }
    map
}

fn security_label(flags: u32, wpa_flags: u32, rsn_flags: u32) -> (String, bool) {
    let mut parts = Vec::new();
    if (rsn_flags & 0x400) != 0 {
        parts.push("WPA3");
    } else if rsn_flags != 0 {
        parts.push("WPA2");
    }
    if wpa_flags != 0 {
        parts.push("WPA1");
    }
    if parts.is_empty() && (flags & 0x1) != 0 {
        parts.push("WEP");
    }
    let open = parts.is_empty();
    (parts.join(" "), open)
}

fn decode_ap(conn: &Connection, ap_path: &str) -> Option<(String, u8, String, bool)> {
    let props = get_all_props(conn, ap_path, NM_AP_IFACE);
    let ssid_bytes = props
        .get("Ssid")
        .and_then(|v| Vec::<u8>::try_from(v.clone()).ok())?;
    let ssid = String::from_utf8_lossy(&ssid_bytes).trim().to_string();
    if ssid.is_empty() {
        return None;
    }
    let signal = props
        .get("Strength")
        .and_then(|v| u8::try_from(v.clone()).ok())
        .unwrap_or(0);
    let flags = props
        .get("Flags")
        .and_then(|v| u32::try_from(v.clone()).ok())
        .unwrap_or(0);
    let wpa = props
        .get("WpaFlags")
        .and_then(|v| u32::try_from(v.clone()).ok())
        .unwrap_or(0);
    let rsn = props
        .get("RsnFlags")
        .and_then(|v| u32::try_from(v.clone()).ok())
        .unwrap_or(0);
    let (security, open) = security_label(flags, wpa, rsn);
    Some((ssid, signal, security, open))
}

pub fn read_state(conn: &Connection) -> WifiState {
    let Some(wifi_on) = get_prop::<bool>(conn, NM_PATH, NM_IFACE, "WirelessEnabled") else {
        return WifiState::default();
    };

    let mut state = WifiState {
        available: true,
        wifi_on,
        ..WifiState::default()
    };

    let Some((dev_path, iface, dev_state, ip4_path)) = find_wifi_device(conn) else {
        return state;
    };

    state.has_adapter = true;
    state.device = iface;
    state.device_path = dev_path.clone();
    if dev_state == 100 {
        // NM_DEVICE_STATE_ACTIVATED = 100
        state.connection_type = "wifi".to_string();
        state.ip_address = read_ip4_address(conn, &ip4_path);
    }

    let saved_map = list_saved_wifi_connections(conn);
    let saved_set: HashSet<String> = saved_map.keys().cloned().collect();
    let mut saved_names: Vec<String> = saved_set.iter().cloned().collect();
    saved_names.sort();
    state.saved_names = saved_names;

    if !wifi_on {
        return state;
    }

    let active_ap_path = get_prop::<OwnedObjectPath>(conn, &dev_path, NM_WIFI_IFACE, "ActiveAccessPoint")
        .map(|o| o.as_str().to_string())
        .filter(|p| !p.is_empty() && p != "/");

    let mut active_ssid = String::new();
    let mut active_signal = 0u8;
    if let Some(ref ap) = active_ap_path {
        if let Some((ssid, sig, _, _)) = decode_ap(conn, ap) {
            active_ssid = ssid;
            active_signal = sig;
        }
    }

    let ap_paths: Vec<OwnedObjectPath> = conn
        .call_method(Some(NM_DEST), dev_path.as_str(), Some(NM_WIFI_IFACE), "GetAllAccessPoints", &())
        .ok()
        .and_then(|r| r.body().deserialize::<Vec<OwnedObjectPath>>().ok())
        .unwrap_or_default();

    let mut by_ssid: HashMap<String, WifiNetwork> = HashMap::new();
    for ap in ap_paths {
        let ap_str = ap.as_str();
        let Some((ssid, signal, security, open)) = decode_ap(conn, ap_str) else {
            continue;
        };
        let in_use = active_ap_path.as_deref() == Some(ap_str)
            || (!active_ssid.is_empty() && ssid == active_ssid);
        let known = saved_set.contains(&ssid);

        match by_ssid.get_mut(&ssid) {
            Some(existing) => {
                if signal > existing.signal {
                    existing.signal = signal;
                    existing.ap_path = ap_str.to_string();
                }
                if in_use {
                    existing.in_use = true;
                }
                if !open && existing.open {
                    existing.open = false;
                    existing.security = security;
                }
            }
            None => {
                by_ssid.insert(
                    ssid.clone(),
                    WifiNetwork {
                        ssid,
                        signal,
                        security,
                        open,
                        in_use,
                        known,
                        hidden: false,
                        ap_path: ap_str.to_string(),
                    },
                );
            }
        }
    }

    if !active_ssid.is_empty() {
        state.active_ssid = active_ssid.clone();
        state.connected_ssid = active_ssid.clone();
        state.connected_signal = active_signal;
        if let Some(net) = by_ssid.get_mut(&active_ssid) {
            net.in_use = true;
            state.connected_signal = net.signal;
        }
    }

    let mut networks: Vec<WifiNetwork> = by_ssid.into_values().collect();
    networks.sort_by(|a, b| {
        b.in_use
            .cmp(&a.in_use)
            .then_with(|| b.signal.cmp(&a.signal))
            .then_with(|| a.ssid.to_lowercase().cmp(&b.ssid.to_lowercase()))
    });
    state.networks = networks;
    state
}

pub fn toggle(conn: &Connection, enabled: Option<bool>) -> Result<(), String> {
    let cur = get_prop::<bool>(conn, NM_PATH, NM_IFACE, "WirelessEnabled")
        .ok_or_else(|| "NetworkManager unavailable".to_string())?;
    let target = enabled.unwrap_or(!cur);
    conn.call_method(
        Some(NM_DEST),
        NM_PATH,
        Some(PROPS_IFACE),
        "Set",
        &(NM_IFACE, "WirelessEnabled", Value::from(target)),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn scan(conn: &Connection) -> Result<(), String> {
    let (dev_path, _, _, _) =
        find_wifi_device(conn).ok_or_else(|| "no Wi-Fi adapter found".to_string())?;
    let opts: HashMap<&str, Value<'_>> = HashMap::new();
    conn.call_method(
        Some(NM_DEST),
        dev_path.as_str(),
        Some(NM_WIFI_IFACE),
        "RequestScan",
        &(opts,),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn disconnect(conn: &Connection) -> Result<(), String> {
    let (dev_path, _, _, _) =
        find_wifi_device(conn).ok_or_else(|| "no Wi-Fi adapter found".to_string())?;
    conn.call_method(
        Some(NM_DEST),
        dev_path.as_str(),
        Some(NM_DEV_IFACE),
        "Disconnect",
        &(),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn forget(conn: &Connection, ssid: &str) -> Result<(), String> {
    let saved = list_saved_wifi_connections(conn);
    let cpath = saved
        .get(ssid)
        .ok_or_else(|| format!("saved connection not found for {ssid}"))?;
    conn.call_method(
        Some(NM_DEST),
        cpath.as_str(),
        Some(NM_CONN_IFACE),
        "Delete",
        &(),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn connect(conn: &Connection, ssid: &str, password: Option<&str>) -> Result<(), String> {
    let s = ssid.trim();
    if s.is_empty() {
        return Err("ssid cannot be empty".to_string());
    }
    let state = read_state(conn);
    if !state.has_adapter || state.device_path.is_empty() {
        return Err("no Wi-Fi adapter found".to_string());
    }
    let dev_obj =
        ObjectPath::try_from(state.device_path.as_str()).map_err(|e| e.to_string())?;

    let ap_path = state
        .networks
        .iter()
        .find(|n| n.ssid == s)
        .map(|n| n.ap_path.clone())
        .unwrap_or_else(|| "/".to_string());
    let ap_obj = ObjectPath::try_from(ap_path.as_str())
        .unwrap_or_else(|_| ObjectPath::from_static_str_unchecked("/"));

    let psk = password.map(str::trim).filter(|p| !p.is_empty());
    let saved = list_saved_wifi_connections(conn);

    // If a saved profile exists and no new password was supplied, activate it directly
    if psk.is_none() {
        if let Some(saved_path) = saved.get(s) {
            let conn_obj =
                ObjectPath::try_from(saved_path.as_str()).map_err(|e| e.to_string())?;
            conn.call_method(
                Some(NM_DEST),
                NM_PATH,
                Some(NM_IFACE),
                "ActivateConnection",
                &(conn_obj, dev_obj, ap_obj),
            )
            .map_err(|e| e.to_string())?;
            return Ok(());
        }
    }

    // Build locale-independent D-Bus connection settings dictionary
    let mut settings: HashMap<&str, HashMap<&str, Value<'_>>> = HashMap::new();

    let mut conn_sec: HashMap<&str, Value<'_>> = HashMap::new();
    conn_sec.insert("type", Value::from("802-11-wireless"));
    conn_sec.insert("id", Value::from(s));
    settings.insert("connection", conn_sec);

    let mut wifi_sec: HashMap<&str, Value<'_>> = HashMap::new();
    wifi_sec.insert("ssid", Value::from(s.as_bytes().to_vec()));
    wifi_sec.insert("mode", Value::from("infrastructure"));
    settings.insert("802-11-wireless", wifi_sec);

    if let Some(secret) = psk {
        // Delete stale saved connection with same SSID if re-entering password
        if let Some(old_path) = saved.get(s) {
            let _ = conn.call_method(
                Some(NM_DEST),
                old_path.as_str(),
                Some(NM_CONN_IFACE),
                "Delete",
                &(),
            );
        }
        let mut sec: HashMap<&str, Value<'_>> = HashMap::new();
        sec.insert("key-mgmt", Value::from("wpa-psk"));
        sec.insert("psk", Value::from(secret));
        settings.insert("802-11-wireless-security", sec);
    }

    conn.call_method(
        Some(NM_DEST),
        NM_PATH,
        Some(NM_IFACE),
        "AddAndActivateConnection",
        &(settings, dev_obj, ap_obj),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}
