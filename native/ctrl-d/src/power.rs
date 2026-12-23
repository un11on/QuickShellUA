use serde::Serialize;
use std::collections::HashMap;
use zbus::blocking::Connection;
use zbus::zvariant::OwnedValue;

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PowerState {
    pub available: bool,
    pub active_profile: String,
    pub profiles: Vec<String>,
    pub backend: String,
}

impl Default for PowerState {
    fn default() -> Self {
        Self {
            available: false,
            active_profile: String::new(),
            profiles: Vec::new(),
            backend: String::new(),
        }
    }
}

const BACKENDS: [(&str, &str, &str); 2] = [
    (
        "org.freedesktop.UPower.PowerProfiles",
        "/org/freedesktop/UPower/PowerProfiles",
        "org.freedesktop.UPower.PowerProfiles",
    ),
    (
        "net.hadess.PowerProfiles",
        "/net/hadess/PowerProfiles",
        "net.hadess.PowerProfiles",
    ),
];

pub fn read_state(conn: &Connection) -> PowerState {
    for (dest, path, iface) in BACKENDS {
        let Ok(reply) = conn.call_method(
            Some(dest),
            path,
            Some("org.freedesktop.DBus.Properties"),
            "GetAll",
            &(iface,),
        ) else {
            continue;
        };
        let Ok(props) = reply.body().deserialize::<HashMap<String, OwnedValue>>() else {
            continue;
        };
        let active = props
            .get("ActiveProfile")
            .and_then(|v| String::try_from(v.clone()).ok())
            .unwrap_or_default();

        let mut profiles = Vec::new();
        if let Some(val) = props.get("Profiles") {
            if let Ok(list) = Vec::<HashMap<String, OwnedValue>>::try_from(val.clone()) {
                for entry in list {
                    if let Some(p) = entry
                        .get("Profile")
                        .and_then(|v| String::try_from(v.clone()).ok())
                    {
                        if !p.is_empty() && !profiles.contains(&p) {
                            profiles.push(p);
                        }
                    }
                }
            }
        }
        if !active.is_empty() || !profiles.is_empty() {
            return PowerState {
                available: true,
                active_profile: active,
                profiles,
                backend: dest.to_string(),
            };
        }
    }
    PowerState::default()
}

pub fn set_profile(conn: &Connection, profile: &str) -> Result<PowerState, String> {
    let p = profile.trim();
    if p.is_empty() {
        return Err("profile cannot be empty".to_string());
    }
    let mut last_err = String::from("power-profiles-daemon unavailable");
    for (dest, path, iface) in BACKENDS {
        let val = zbus::zvariant::Value::from(p);
        match conn.call_method(
            Some(dest),
            path,
            Some("org.freedesktop.DBus.Properties"),
            "Set",
            &(iface, "ActiveProfile", val),
        ) {
            Ok(_) => return Ok(read_state(conn)),
            Err(e) => last_err = e.to_string(),
        }
    }
    Err(last_err)
}
