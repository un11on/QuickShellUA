use serde::Serialize;
use std::collections::HashMap;
use zbus::blocking::Connection;
use zbus::zvariant::{ObjectPath, OwnedValue};

const MPRIS_PREFIX: &str = "org.mpris.MediaPlayer2.";
const MPRIS_PATH: &str = "/org/mpris/MediaPlayer2";
const MPRIS_ROOT_IFACE: &str = "org.mpris.MediaPlayer2";
const MPRIS_PLAYER_IFACE: &str = "org.mpris.MediaPlayer2.Player";
const PROPS_IFACE: &str = "org.freedesktop.DBus.Properties";

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PlayerInfo {
    pub bus_name: String,
    pub identity: String,
    pub desktop_entry: String,
    pub status: String, // "Playing" | "Paused" | "Stopped"
    pub playing: bool,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub art_url: String,
    pub url: String,
    pub track_id: String,
    pub length_sec: f64,
    pub position_sec: f64,
    pub volume: f64,
    pub can_play: bool,
    pub can_pause: bool,
    pub can_go_next: bool,
    pub can_go_previous: bool,
    pub can_seek: bool,
    pub media_type: String, // "music" | "video"
}

#[derive(Debug, Clone, Default, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MediaState {
    pub available: bool,
    pub active_bus: String,
    pub active: Option<PlayerInfo>,
    pub players: Vec<PlayerInfo>,
}

fn get_all_props(conn: &Connection, dest: &str, iface: &str) -> HashMap<String, OwnedValue> {
    conn.call_method(Some(dest), MPRIS_PATH, Some(PROPS_IFACE), "GetAll", &(iface,))
        .ok()
        .and_then(|r| r.body().deserialize::<HashMap<String, OwnedValue>>().ok())
        .unwrap_or_default()
}

fn str_prop(map: &HashMap<String, OwnedValue>, key: &str) -> String {
    map.get(key)
        .and_then(|v| String::try_from(v.clone()).ok())
        .unwrap_or_default()
}

fn bool_prop(map: &HashMap<String, OwnedValue>, key: &str) -> bool {
    map.get(key)
        .and_then(|v| bool::try_from(v.clone()).ok())
        .unwrap_or(false)
}

fn f64_prop(map: &HashMap<String, OwnedValue>, key: &str) -> f64 {
    map.get(key)
        .and_then(|v| f64::try_from(v.clone()).ok())
        .unwrap_or(1.0)
}

fn i64_prop(map: &HashMap<String, OwnedValue>, key: &str) -> i64 {
    map.get(key)
        .and_then(|v| {
            i64::try_from(v.clone())
                .or_else(|_| u64::try_from(v.clone()).map(|u| u as i64))
                .ok()
        })
        .unwrap_or(0)
}

fn detect_media_type(url: &str, identity: &str, desktop_entry: &str) -> String {
    let lurl = url.to_lowercase();
    for ext in [".mkv", ".mp4", ".m4v", ".webm", ".avi", ".mov", ".mpg", ".mpeg"] {
        if lurl.contains(ext) {
            return "video".to_string();
        }
    }
    for host in ["youtube.com", "youtu.be", "vimeo.com", "twitch.tv", "netflix.com", "kick.com"] {
        if lurl.contains(host) {
            return "video".to_string();
        }
    }
    let id = format!("{identity} {desktop_entry}").to_lowercase();
    for app in ["mpv", "celluloid", "haruna", "totem", "dragon", "smplayer", "kodi"] {
        if id.contains(app) {
            return "video".to_string();
        }
    }
    "music".to_string()
}

fn read_player(conn: &Connection, bus_name: &str) -> Option<PlayerInfo> {
    let root_props = get_all_props(conn, bus_name, MPRIS_ROOT_IFACE);
    let p_props = get_all_props(conn, bus_name, MPRIS_PLAYER_IFACE);
    if p_props.is_empty() {
        return None;
    }

    let identity = str_prop(&root_props, "Identity");
    let desktop_entry = str_prop(&root_props, "DesktopEntry");
    let status = {
        let s = str_prop(&p_props, "PlaybackStatus");
        if s.is_empty() { "Stopped".to_string() } else { s }
    };
    let playing = status == "Playing";

    let meta: HashMap<String, OwnedValue> = p_props
        .get("Metadata")
        .and_then(|v| HashMap::<String, OwnedValue>::try_from(v.clone()).ok())
        .unwrap_or_default();

    let title = str_prop(&meta, "xesam:title");
    let artist = meta
        .get("xesam:artist")
        .and_then(|v| Vec::<String>::try_from(v.clone()).ok())
        .map(|v| v.into_iter().filter(|s| !s.trim().is_empty()).collect::<Vec<_>>().join(", "))
        .filter(|s| !s.is_empty())
        .or_else(|| {
            meta.get("xesam:albumArtist")
                .and_then(|v| Vec::<String>::try_from(v.clone()).ok())
                .map(|v| v.join(", "))
        })
        .unwrap_or_default();
    let album = str_prop(&meta, "xesam:album");
    let art_url = str_prop(&meta, "mpris:artUrl");
    let url = str_prop(&meta, "xesam:url");
    let track_id = meta
        .get("mpris:trackid")
        .and_then(|v| {
            String::try_from(v.clone())
                .or_else(|_| zbus::zvariant::OwnedObjectPath::try_from(v.clone()).map(|o| o.as_str().to_string()))
                .ok()
        })
        .unwrap_or_default();
    let length_us = i64_prop(&meta, "mpris:length");
    let pos_us = i64_prop(&p_props, "Position");

    let media_type = detect_media_type(&url, &identity, &desktop_entry);

    Some(PlayerInfo {
        bus_name: bus_name.to_string(),
        identity: if identity.is_empty() {
            bus_name.trim_start_matches(MPRIS_PREFIX).to_string()
        } else {
            identity
        },
        desktop_entry,
        status,
        playing,
        title,
        artist,
        album,
        art_url,
        url,
        track_id,
        length_sec: (length_us.max(0) as f64) / 1_000_000.0,
        position_sec: (pos_us.max(0) as f64) / 1_000_000.0,
        volume: f64_prop(&p_props, "Volume").clamp(0.0, 1.5),
        can_play: bool_prop(&p_props, "CanPlay"),
        can_pause: bool_prop(&p_props, "CanPause"),
        can_go_next: bool_prop(&p_props, "CanGoNext"),
        can_go_previous: bool_prop(&p_props, "CanGoPrevious"),
        can_seek: bool_prop(&p_props, "CanSeek"),
        media_type,
    })
}

pub fn read_state(conn: &Connection, preferred_bus: Option<&str>) -> MediaState {
    let Ok(reply) = conn.call_method(
        Some("org.freedesktop.DBus"),
        "/org/freedesktop/DBus",
        Some("org.freedesktop.DBus"),
        "ListNames",
        &(),
    ) else {
        return MediaState::default();
    };
    let Ok(names) = reply.body().deserialize::<Vec<String>>() else {
        return MediaState::default();
    };

    let mut players = Vec::new();
    for name in names {
        if name.starts_with(MPRIS_PREFIX) {
            if let Some(p) = read_player(conn, &name) {
                players.push(p);
            }
        }
    }
    players.sort_by(|a, b| {
        b.playing
            .cmp(&a.playing)
            .then_with(|| a.identity.to_lowercase().cmp(&b.identity.to_lowercase()))
    });

    let active = preferred_bus
        .filter(|b| !b.is_empty())
        .and_then(|b| players.iter().find(|p| p.bus_name == b).cloned())
        .or_else(|| players.iter().find(|p| p.playing).cloned())
        .or_else(|| players.iter().find(|p| p.status == "Paused").cloned())
        .or_else(|| players.first().cloned());

    let active_bus = active.as_ref().map(|p| p.bus_name.clone()).unwrap_or_default();

    MediaState {
        available: true,
        active_bus,
        active,
        players,
    }
}

fn resolve_target_bus(conn: &Connection, bus: Option<&str>, preferred: Option<&str>) -> Result<String, String> {
    if let Some(b) = bus.filter(|s| !s.is_empty()) {
        return Ok(b.to_string());
    }
    let st = read_state(conn, preferred);
    if !st.active_bus.is_empty() {
        return Ok(st.active_bus);
    }
    Err("no active MPRIS player".to_string())
}

pub fn call_simple(conn: &Connection, bus: Option<&str>, preferred: Option<&str>, method: &str) -> Result<(), String> {
    let dest = resolve_target_bus(conn, bus, preferred)?;
    conn.call_method(Some(dest.as_str()), MPRIS_PATH, Some(MPRIS_PLAYER_IFACE), method, &())
        .map_err(|e| e.to_string())?;
    Ok(())
}

/// Pauses every currently playing MPRIS player. Returns the number of players paused.
pub fn pause_all_playing(conn: &Connection) -> usize {
    let st = read_state(conn, None);
    let mut paused = 0usize;
    for p in st.players {
        if !p.playing {
            continue;
        }
        if conn
            .call_method(
                Some(p.bus_name.as_str()),
                MPRIS_PATH,
                Some(MPRIS_PLAYER_IFACE),
                "Pause",
                &(),
            )
            .is_ok()
        {
            paused += 1;
        }
    }
    paused
}

pub fn clamp_seek_sec(position_sec: f64, length_sec: f64) -> f64 {
    if !position_sec.is_finite() || position_sec <= 0.0 {
        return 0.0;
    }
    if length_sec.is_finite() && length_sec > 0.5 {
        position_sec.min((length_sec - 0.5).max(0.0))
    } else {
        position_sec
    }
}

pub fn sec_to_us(sec: f64) -> i64 {
    if !sec.is_finite() || sec <= 0.0 {
        return 0;
    }
    (sec * 1_000_000.0).round() as i64
}

pub fn is_valid_track_id(track_id: &str) -> bool {
    !track_id.is_empty()
        && track_id.starts_with('/')
        && track_id != "/org/mpris/MediaPlayer2/TrackList/NoTrack"
}

pub fn seek(conn: &Connection, bus: Option<&str>, preferred: Option<&str>, position_sec: f64) -> Result<(), String> {
    let dest = resolve_target_bus(conn, bus, preferred)?;
    let st = read_state(conn, Some(&dest));
    let (cur_pos_sec, cur_len_sec, track_id) = st
        .active
        .as_ref()
        .map(|p| (p.position_sec, p.length_sec, p.track_id.clone()))
        .unwrap_or((0.0, 0.0, String::new()));

    let target_sec = clamp_seek_sec(position_sec, cur_len_sec);
    let target_us = sec_to_us(target_sec);

    // 1. Try absolute SetPosition when mpris:trackid is valid
    if is_valid_track_id(&track_id) {
        if let Ok(obj) = ObjectPath::try_from(track_id.as_str()) {
            if conn
                .call_method(
                    Some(dest.as_str()),
                    MPRIS_PATH,
                    Some(MPRIS_PLAYER_IFACE),
                    "SetPosition",
                    &(obj, target_us),
                )
                .is_ok()
            {
                return Ok(());
            }
        }
    }

    // 2. Fallback to relative Seek(offset_us) for Spotify / browsers / players with NoTrack or rejected SetPosition
    let current_us = sec_to_us(cur_pos_sec);
    let offset_us = target_us - current_us;
    conn.call_method(
        Some(dest.as_str()),
        MPRIS_PATH,
        Some(MPRIS_PLAYER_IFACE),
        "Seek",
        &(offset_us,),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

#[cfg(test)]
mod seek_tests {
    use super::*;

    #[test]
    fn clamp_seek_respects_bounds_and_margin() {
        assert_eq!(clamp_seek_sec(-5.0, 180.0), 0.0);
        assert_eq!(clamp_seek_sec(f64::NAN, 180.0), 0.0);
        assert_eq!(clamp_seek_sec(200.0, 180.0), 179.5);
        assert_eq!(clamp_seek_sec(42.5, 180.0), 42.5);
        assert_eq!(clamp_seek_sec(10.0, 0.0), 10.0);
    }

    #[test]
    fn track_id_validation_rejects_empty_and_notrack() {
        assert!(!is_valid_track_id(""));
        assert!(!is_valid_track_id("spotify:track:abc"));
        assert!(!is_valid_track_id("/org/mpris/MediaPlayer2/TrackList/NoTrack"));
        assert!(is_valid_track_id("/com/spotify/track/3n3Ppam7vgaVa1iaRUc9Lp"));
    }

    #[test]
    fn sec_to_us_converts_accurately() {
        assert_eq!(sec_to_us(0.0), 0);
        assert_eq!(sec_to_us(-3.0), 0);
        assert_eq!(sec_to_us(12.5), 12_500_000);
    }
}
