use serde::Serialize;
use std::collections::HashMap;
use zbus::blocking::Connection;
use zbus::zvariant::OwnedValue;

#[derive(Debug, Clone, Default, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PowerState {
    pub available: bool,
    pub has_power_profiles: bool,
    pub active_profile: String,
    pub profiles: Vec<String>,
    pub backend: String,
}

/// Returns true only if `/sys/firmware/acpi/platform_profile` exists and is writable
/// by the current user (prevents `Permission denied` errors on standard desktops).
pub fn platform_profile_writable() -> bool {
    std::fs::OpenOptions::new()
        .write(true)
        .open("/sys/firmware/acpi/platform_profile")
        .is_ok()
}

fn read_acpi_platform_state() -> Option<PowerState> {
    if !platform_profile_writable() {
        return None;
    }
    let active = std::fs::read_to_string("/sys/firmware/acpi/platform_profile")
        .ok()?
        .trim()
        .to_string();
    if active.is_empty() {
        return None;
    }
    let profiles: Vec<String> = std::fs::read_to_string("/sys/firmware/acpi/platform_profile_choices")
        .map(|s| s.split_whitespace().map(String::from).collect())
        .unwrap_or_default();
    Some(PowerState {
        available: true,
        has_power_profiles: true,
        active_profile: active,
        profiles,
        backend: "acpi-platform-profile".to_string(),
    })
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
                has_power_profiles: true,
                active_profile: active,
                profiles,
                backend: dest.to_string(),
            };
        }
    }
    read_acpi_platform_state().unwrap_or_default()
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

/// Non-destructive Eco Mode auto-trigger state machine (tested in workspace unit tests).
#[allow(dead_code)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EcoAction {
    None,
    Activate,
    Restore,
}

#[allow(dead_code)]
#[derive(Debug, Clone)]
pub struct EcoStateMachine {
    pub auto_enabled: bool,
    pub threshold_percent: u8,
    pub active: bool,
    pub activated_by_auto: bool,
    pub manual_dismissed_on_battery: bool,
}

impl Default for EcoStateMachine {
    fn default() -> Self {
        Self {
            auto_enabled: true,
            threshold_percent: 20,
            active: false,
            activated_by_auto: false,
            manual_dismissed_on_battery: false,
        }
    }
}

#[allow(dead_code)]
impl EcoStateMachine {
    pub fn on_battery_update(&mut self, on_battery: bool, percent: u8) -> EcoAction {
        if !on_battery {
            self.manual_dismissed_on_battery = false;
            if self.active && self.activated_by_auto {
                self.active = false;
                self.activated_by_auto = false;
                return EcoAction::Restore;
            }
            return EcoAction::None;
        }

        if self.auto_enabled
            && !self.active
            && !self.manual_dismissed_on_battery
            && percent <= self.threshold_percent
        {
            self.active = true;
            self.activated_by_auto = true;
            return EcoAction::Activate;
        }
        EcoAction::None
    }

    pub fn set_manual(&mut self, enable: bool, on_battery: bool) -> EcoAction {
        if enable {
            self.manual_dismissed_on_battery = false;
            if !self.active {
                self.active = true;
                self.activated_by_auto = false;
                return EcoAction::Activate;
            }
            EcoAction::None
        } else {
            if on_battery {
                self.manual_dismissed_on_battery = true;
            }
            if self.active {
                self.active = false;
                self.activated_by_auto = false;
                return EcoAction::Restore;
            }
            EcoAction::None
        }
    }
}

#[cfg(test)]
mod eco_tests {
    use super::*;

    #[test]
    fn eco_auto_triggers_on_low_battery_and_restores_on_ac() {
        let mut sm = EcoStateMachine::default();
        assert_eq!(sm.on_battery_update(true, 45), EcoAction::None);
        assert_eq!(sm.on_battery_update(true, 20), EcoAction::Activate);
        assert!(sm.active && sm.activated_by_auto);
        // Repeated low-battery ticks do not re-trigger
        assert_eq!(sm.on_battery_update(true, 18), EcoAction::None);
        // Plugging in AC restores previous settings
        assert_eq!(sm.on_battery_update(false, 19), EcoAction::Restore);
        assert!(!sm.active);
    }

    #[test]
    fn eco_respects_manual_dismiss_until_ac_reconnect() {
        let mut sm = EcoStateMachine::default();
        assert_eq!(sm.on_battery_update(true, 15), EcoAction::Activate);
        assert_eq!(sm.set_manual(false, true), EcoAction::Restore);
        // Still on battery below threshold: user explicitly disabled Eco, do not fight them
        assert_eq!(sm.on_battery_update(true, 14), EcoAction::None);
        // After AC reconnect and unplugging again, auto-trigger works again
        assert_eq!(sm.on_battery_update(false, 50), EcoAction::None);
        assert_eq!(sm.on_battery_update(true, 19), EcoAction::Activate);
    }
}
