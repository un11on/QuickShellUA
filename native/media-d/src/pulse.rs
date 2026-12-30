use serde::Serialize;
use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

// PulseAudio native protocol constants (supported by pipewire-pulse & PulseAudio)
const PA_PROTOCOL_VERSION: u32 = 35;
const PA_VOLUME_NORM: u32 = 0x10000;
const PA_VOLUME_MAX: u32 = 0x7FFF_FFFF / 2;
const PA_INVALID_INDEX: u32 = 0xFFFF_FFFF;

const PA_COMMAND_ERROR: u32 = 0;
const PA_COMMAND_REPLY: u32 = 2;
const PA_COMMAND_AUTH: u32 = 8;
const PA_COMMAND_SET_CLIENT_NAME: u32 = 9;
const PA_COMMAND_GET_SERVER_INFO: u32 = 20;
const PA_COMMAND_GET_SINK_INFO_LIST: u32 = 22;
const PA_COMMAND_GET_SOURCE_INFO_LIST: u32 = 24;
const PA_COMMAND_GET_SINK_INPUT_INFO_LIST: u32 = 30;
const PA_COMMAND_SUBSCRIBE: u32 = 35;
const PA_COMMAND_SET_SINK_VOLUME: u32 = 36;
const PA_COMMAND_SET_SINK_INPUT_VOLUME: u32 = 37;
const PA_COMMAND_SET_SOURCE_VOLUME: u32 = 38;
const PA_COMMAND_SET_SINK_MUTE: u32 = 39;
const PA_COMMAND_SET_SOURCE_MUTE: u32 = 40;
const PA_COMMAND_SET_DEFAULT_SINK: u32 = 44;
const PA_COMMAND_SET_DEFAULT_SOURCE: u32 = 45;
const PA_COMMAND_SUBSCRIBE_EVENT: u32 = 61;
const PA_COMMAND_MOVE_SINK_INPUT: u32 = 67;
const PA_COMMAND_SET_SINK_INPUT_MUTE: u32 = 69;

const PA_SUBSCRIPTION_MASK_SINK: u32 = 0x0001;
const PA_SUBSCRIPTION_MASK_SOURCE: u32 = 0x0002;
const PA_SUBSCRIPTION_MASK_SINK_INPUT: u32 = 0x0004;
const PA_SUBSCRIPTION_MASK_SOURCE_OUTPUT: u32 = 0x0008;
const PA_SUBSCRIPTION_MASK_SERVER: u32 = 0x0080;

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AudioDevice {
    pub index: u32,
    pub name: String,
    pub description: String,
    pub volume: f64,
    pub muted: bool,
    pub channels: u8,
    pub is_default: bool,
    pub active_port: String,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AudioStream {
    pub index: u32,
    pub name: String,
    pub app_name: String,
    pub icon: String,
    pub sink_index: u32,
    pub volume: f64,
    pub muted: bool,
    pub channels: u8,
    pub corked: bool,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AudioState {
    pub available: bool,
    pub backend: String,
    pub default_sink: String,
    pub default_source: String,
    pub sink_volume: f64,
    pub sink_muted: bool,
    pub source_volume: f64,
    pub source_muted: bool,
    pub sinks: Vec<AudioDevice>,
    pub sources: Vec<AudioDevice>,
    pub streams: Vec<AudioStream>,
}

impl Default for AudioState {
    fn default() -> Self {
        Self {
            available: false,
            backend: "none".to_string(),
            default_sink: String::new(),
            default_source: String::new(),
            sink_volume: 0.0,
            sink_muted: false,
            source_volume: 0.0,
            source_muted: false,
            sinks: Vec::new(),
            sources: Vec::new(),
            streams: Vec::new(),
        }
    }
}

pub fn classify_audio_backend(server_name: &str) -> &'static str {
    let low = server_name.trim().to_ascii_lowercase();
    if low.is_empty() {
        return "none";
    }
    if low.contains("pipewire") {
        "pipewire"
    } else {
        "pulseaudio"
    }
}

// ---------------- Tagstruct Writer ----------------
struct TagWriter {
    buf: Vec<u8>,
}

impl TagWriter {
    fn new() -> Self {
        Self { buf: Vec::with_capacity(128) }
    }
    fn put_u32(&mut self, v: u32) {
        self.buf.push(b'L');
        self.buf.extend_from_slice(&v.to_be_bytes());
    }
    fn put_bool(&mut self, v: bool) {
        self.buf.push(if v { b'1' } else { b'0' });
    }
    fn put_string(&mut self, s: Option<&str>) {
        match s {
            Some(st) => {
                self.buf.push(b't');
                self.buf.extend_from_slice(st.as_bytes());
                self.buf.push(0);
            }
            None => self.buf.push(b'N'),
        }
    }
    fn put_arbitrary(&mut self, data: &[u8]) {
        self.buf.push(b'x');
        self.buf.extend_from_slice(&(data.len() as u32).to_be_bytes());
        self.buf.extend_from_slice(data);
    }
    fn put_cvolume(&mut self, channels: u8, vol: u32) {
        let ch = channels.clamp(1, 32);
        self.buf.push(b'v');
        self.buf.push(ch);
        for _ in 0..ch {
            self.buf.extend_from_slice(&vol.to_be_bytes());
        }
    }
    fn put_proplist(&mut self, props: &[(&str, &str)]) {
        self.buf.push(b'P');
        for (k, v) in props {
            self.put_string(Some(k));
            let mut val = v.as_bytes().to_vec();
            val.push(0);
            self.put_u32(val.len() as u32);
            self.put_arbitrary(&val);
        }
        self.put_string(None);
    }
}

// ---------------- Tagstruct Reader ----------------
struct TagReader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> TagReader<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }
    fn remaining(&self) -> usize {
        self.buf.len().saturating_sub(self.pos)
    }
    fn read_bytes(&mut self, n: usize) -> Option<&'a [u8]> {
        if self.pos + n > self.buf.len() {
            return None;
        }
        let s = &self.buf[self.pos..self.pos + n];
        self.pos += n;
        Some(s)
    }
    fn read_u8_raw(&mut self) -> Option<u8> {
        Some(self.read_bytes(1)?[0])
    }
    fn read_u32_raw(&mut self) -> Option<u32> {
        let b = self.read_bytes(4)?;
        Some(u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
    }
    fn get_u32(&mut self) -> Option<u32> {
        if self.read_u8_raw()? != b'L' {
            return None;
        }
        self.read_u32_raw()
    }
    fn get_u8(&mut self) -> Option<u8> {
        if self.read_u8_raw()? != b'B' {
            return None;
        }
        self.read_u8_raw()
    }
    fn get_bool(&mut self) -> Option<bool> {
        match self.read_u8_raw()? {
            b'1' => Some(true),
            b'0' => Some(false),
            _ => None,
        }
    }
    fn get_string(&mut self) -> Option<Option<String>> {
        match self.read_u8_raw()? {
            b'N' => Some(None),
            b't' => {
                let start = self.pos;
                while self.pos < self.buf.len() && self.buf[self.pos] != 0 {
                    self.pos += 1;
                }
                if self.pos >= self.buf.len() {
                    return None;
                }
                let s = String::from_utf8_lossy(&self.buf[start..self.pos]).to_string();
                self.pos += 1; // NUL
                Some(Some(s))
            }
            _ => None,
        }
    }
    fn get_cvolume(&mut self) -> Option<(u8, f64)> {
        if self.read_u8_raw()? != b'v' {
            return None;
        }
        let ch = self.read_u8_raw()?;
        let mut sum = 0u64;
        for _ in 0..ch {
            sum += self.read_u32_raw()? as u64;
        }
        let avg = if ch > 0 {
            (sum as f64 / ch as f64) / PA_VOLUME_NORM as f64
        } else {
            0.0
        };
        Some((ch.max(1), (avg * 1000.0).round() / 1000.0))
    }
    fn get_proplist(&mut self) -> Option<HashMap<String, String>> {
        if self.read_u8_raw()? != b'P' {
            return None;
        }
        let mut map = HashMap::new();
        while let Some(k) = self.get_string()? {
            let _len = self.get_u32()?;
            if self.read_u8_raw()? != b'x' {
                return None;
            }
            let alen = self.read_u32_raw()? as usize;
            let raw = self.read_bytes(alen)?;
            let trimmed = raw.strip_suffix(&[0]).unwrap_or(raw);
            map.insert(k, String::from_utf8_lossy(trimmed).to_string());
        }
        Some(map)
    }
    fn skip_sample_spec(&mut self) -> Option<()> {
        if self.read_u8_raw()? != b'a' {
            return None;
        }
        self.read_bytes(6)?;
        Some(())
    }
    fn skip_channel_map(&mut self) -> Option<()> {
        if self.read_u8_raw()? != b'm' {
            return None;
        }
        let ch = self.read_u8_raw()? as usize;
        self.read_bytes(ch)?;
        Some(())
    }
    fn skip_usec(&mut self) -> Option<()> {
        if self.read_u8_raw()? != b'U' {
            return None;
        }
        self.read_bytes(8)?;
        Some(())
    }
    fn skip_volume(&mut self) -> Option<()> {
        if self.read_u8_raw()? != b'V' {
            return None;
        }
        self.read_bytes(4)?;
        Some(())
    }
    fn skip_format_info(&mut self) -> Option<()> {
        if self.read_u8_raw()? != b'f' {
            return None;
        }
        let _enc = self.get_u8()?;
        let _pl = self.get_proplist()?;
        Some(())
    }
    fn read_ports(&mut self) -> Option<String> {
        let n = self.get_u32()?;
        for _ in 0..n {
            let _name = self.get_string()?;
            let _desc = self.get_string()?;
            let _prio = self.get_u32()?;
            let _avail = self.get_u32()?;
            // Protocol >= 34 adds availability_group (string) and type (u32)
            let _avail_group = self.get_string()?;
            let _port_type = self.get_u32()?;
        }
        let active = self.get_string()?.unwrap_or_default();
        Some(active)
    }
    fn skip_formats(&mut self) -> Option<()> {
        let n = self.get_u8()?;
        for _ in 0..n {
            self.skip_format_info()?;
        }
        Some(())
    }
}

pub struct PulseClient {
    stream: UnixStream,
    next_tag: u32,
}

fn pulse_socket_path() -> PathBuf {
    if let Ok(rt) = env::var("XDG_RUNTIME_DIR") {
        let p = PathBuf::from(rt).join("pulse/native");
        if p.exists() {
            return p;
        }
    }
    let uid = unsafe { libc::getuid() };
    PathBuf::from(format!("/run/user/{uid}/pulse/native"))
}

fn read_pulse_cookie() -> Vec<u8> {
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    for cand in [
        PathBuf::from(&home).join(".config/pulse/cookie"),
        PathBuf::from(&home).join(".pulse-cookie"),
    ] {
        if let Ok(bytes) = fs::read(&cand) {
            if bytes.len() == 256 {
                return bytes;
            }
        }
    }
    vec![0u8; 256]
}

impl PulseClient {
    pub fn connect() -> Result<Self, String> {
        let path = pulse_socket_path();
        let stream = UnixStream::connect(&path)
            .map_err(|e| format!("pulse socket connect failed ({}): {e}", path.display()))?;
        let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
        let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
        let mut client = Self {
            stream,
            next_tag: 1,
        };
        client.authenticate()?;
        Ok(client)
    }

    pub fn set_read_timeout(&self, dur: Option<Duration>) {
        let _ = self.stream.set_read_timeout(dur);
    }

    fn send_packet(&mut self, payload: &[u8]) -> Result<(), String> {
        let mut hdr = [0u8; 20];
        hdr[0..4].copy_from_slice(&(payload.len() as u32).to_be_bytes());
        hdr[4..8].copy_from_slice(&PA_INVALID_INDEX.to_be_bytes());
        self.stream.write_all(&hdr).map_err(|e| e.to_string())?;
        self.stream.write_all(payload).map_err(|e| e.to_string())?;
        self.stream.flush().map_err(|e| e.to_string())
    }

    pub fn read_packet(&mut self) -> Result<(u32, u32, Vec<u8>), String> {
        let mut hdr = [0u8; 20];
        self.stream.read_exact(&mut hdr).map_err(|e| e.to_string())?;
        let len = u32::from_be_bytes([hdr[0], hdr[1], hdr[2], hdr[3]]) as usize;
        if len > 16 * 1024 * 1024 {
            return Err(format!("oversized pulse packet: {len}"));
        }
        let mut body = vec![0u8; len];
        self.stream.read_exact(&mut body).map_err(|e| e.to_string())?;
        let mut r = TagReader::new(&body);
        let cmd = r.get_u32().ok_or("missing pulse command")?;
        let tag = r.get_u32().ok_or("missing pulse tag")?;
        Ok((cmd, tag, body))
    }

    fn call(&mut self, cmd: u32, build_args: impl FnOnce(&mut TagWriter)) -> Result<Vec<u8>, String> {
        let tag = self.next_tag;
        self.next_tag = self.next_tag.wrapping_add(1).max(1);
        let mut w = TagWriter::new();
        w.put_u32(cmd);
        w.put_u32(tag);
        build_args(&mut w);
        self.send_packet(&w.buf)?;

        loop {
            let (rcmd, rtag, body) = self.read_packet()?;
            if rcmd == PA_COMMAND_SUBSCRIBE_EVENT {
                continue;
            }
            if rtag != tag {
                continue;
            }
            if rcmd == PA_COMMAND_ERROR {
                let mut r = TagReader::new(&body);
                let _ = r.get_u32();
                let _ = r.get_u32();
                let code = r.get_u32().unwrap_or(0);
                return Err(format!("pulse error code {code}"));
            }
            if rcmd == PA_COMMAND_REPLY {
                return Ok(body);
            }
        }
    }

    fn authenticate(&mut self) -> Result<(), String> {
        let cookie = read_pulse_cookie();
        let _ = self.call(PA_COMMAND_AUTH, |w| {
            w.put_u32(PA_PROTOCOL_VERSION);
            w.put_arbitrary(&cookie);
        })?;
        let _ = self.call(PA_COMMAND_SET_CLIENT_NAME, |w| {
            w.put_proplist(&[
                ("application.name", "QuickShellUA media-d"),
                ("application.id", "org.quickshellua.media-d"),
            ]);
        })?;
        Ok(())
    }

    pub fn subscribe(&mut self) -> Result<(), String> {
        let mask = PA_SUBSCRIPTION_MASK_SINK
            | PA_SUBSCRIPTION_MASK_SOURCE
            | PA_SUBSCRIPTION_MASK_SINK_INPUT
            | PA_SUBSCRIPTION_MASK_SOURCE_OUTPUT
            | PA_SUBSCRIPTION_MASK_SERVER;
        let _ = self.call(PA_COMMAND_SUBSCRIBE, |w| {
            w.put_u32(mask);
        })?;
        Ok(())
    }

    pub fn read_state(&mut self) -> Result<AudioState, String> {
        let (server_pkg, def_sink, def_source) = self.get_server_info()?;
        let backend = classify_audio_backend(&server_pkg).to_string();
        let mut sinks = self.get_sink_list(&def_sink).unwrap_or_default();
        let mut sources = self.get_source_list(&def_source).unwrap_or_default();
        let streams = self.get_sink_input_list().unwrap_or_default();

        sinks.sort_by(|a, b| b.is_default.cmp(&a.is_default).then_with(|| a.index.cmp(&b.index)));
        sources.sort_by(|a, b| b.is_default.cmp(&a.is_default).then_with(|| a.index.cmp(&b.index)));

        let (sink_volume, sink_muted) = sinks
            .iter()
            .find(|s| s.is_default)
            .or_else(|| sinks.first())
            .map(|s| (s.volume, s.muted))
            .unwrap_or((0.0, false));
        let (source_volume, source_muted) = sources
            .iter()
            .find(|s| s.is_default)
            .or_else(|| sources.first())
            .map(|s| (s.volume, s.muted))
            .unwrap_or((0.0, false));

        Ok(AudioState {
            available: true,
            backend,
            default_sink: def_sink,
            default_source: def_source,
            sink_volume,
            sink_muted,
            source_volume,
            source_muted,
            sinks,
            sources,
            streams,
        })
    }

    fn get_server_info(&mut self) -> Result<(String, String, String), String> {
        let body = self.call(PA_COMMAND_GET_SERVER_INFO, |_| {})?;
        let mut r = TagReader::new(&body);
        let _ = r.get_u32();
        let _ = r.get_u32();
        let pkg = r.get_string().flatten().unwrap_or_default();
        let _ver = r.get_string();
        let _user = r.get_string();
        let _host = r.get_string();
        let _ = r.skip_sample_spec();
        let def_sink = r.get_string().flatten().unwrap_or_default();
        let def_source = r.get_string().flatten().unwrap_or_default();
        Ok((pkg, def_sink, def_source))
    }

    fn parse_device_entry(r: &mut TagReader<'_>, default_name: &str, is_source: bool) -> Option<AudioDevice> {
        let index = r.get_u32()?;
        let name = r.get_string()?.unwrap_or_default();
        let description = r.get_string()?.unwrap_or_else(|| name.clone());
        r.skip_sample_spec()?;
        r.skip_channel_map()?;
        let _owner_mod = r.get_u32()?;
        let (channels, volume) = r.get_cvolume()?;
        let muted = r.get_bool()?;
        let _monitor_idx = r.get_u32()?;
        let _monitor_name = r.get_string()?;
        r.skip_usec()?; // latency
        let _driver = r.get_string()?;
        let _flags = r.get_u32()?;
        let _proplist = r.get_proplist()?;
        r.skip_usec()?; // configured_latency
        r.skip_volume()?; // base_volume
        let _state = r.get_u32()?;
        let _n_vol_steps = r.get_u32()?;
        let _card = r.get_u32()?;
        let active_port = r.read_ports()?;
        r.skip_formats()?;
        let _ = is_source;
        Some(AudioDevice {
            index,
            is_default: !default_name.is_empty() && name == default_name,
            name,
            description,
            volume,
            muted,
            channels,
            active_port,
        })
    }

    fn get_sink_list(&mut self, default_sink: &str) -> Result<Vec<AudioDevice>, String> {
        let body = self.call(PA_COMMAND_GET_SINK_INFO_LIST, |_| {})?;
        let mut r = TagReader::new(&body);
        let _ = r.get_u32();
        let _ = r.get_u32();
        let mut out = Vec::new();
        while r.remaining() > 0 {
            let Some(dev) = Self::parse_device_entry(&mut r, default_sink, false) else {
                break;
            };
            out.push(dev);
        }
        Ok(out)
    }

    fn get_source_list(&mut self, default_source: &str) -> Result<Vec<AudioDevice>, String> {
        let body = self.call(PA_COMMAND_GET_SOURCE_INFO_LIST, |_| {})?;
        let mut r = TagReader::new(&body);
        let _ = r.get_u32();
        let _ = r.get_u32();
        let mut out = Vec::new();
        while r.remaining() > 0 {
            let Some(dev) = Self::parse_device_entry(&mut r, default_source, true) else {
                break;
            };
            // Skip monitor sources (mirroring AudioControlPopup)
            if dev.name.ends_with(".monitor") {
                continue;
            }
            out.push(dev);
        }
        Ok(out)
    }

    fn get_sink_input_list(&mut self) -> Result<Vec<AudioStream>, String> {
        let body = self.call(PA_COMMAND_GET_SINK_INPUT_INFO_LIST, |_| {})?;
        let mut r = TagReader::new(&body);
        let _ = r.get_u32();
        let _ = r.get_u32();
        let mut out = Vec::new();
        while r.remaining() > 0 {
            let Some(index) = r.get_u32() else { break };
            let Some(name_opt) = r.get_string() else { break };
            let _owner_mod = r.get_u32();
            let _client = r.get_u32();
            let Some(sink_index) = r.get_u32() else { break };
            if r.skip_sample_spec().is_none() || r.skip_channel_map().is_none() {
                break;
            }
            let Some((channels, volume)) = r.get_cvolume() else { break };
            let _ = r.skip_usec(); // buffer_usec
            let _ = r.skip_usec(); // sink_usec
            let _resample = r.get_string();
            let _driver = r.get_string();
            let muted = r.get_bool().unwrap_or(false);
            let proplist = r.get_proplist().unwrap_or_default();
            let corked = r.get_bool().unwrap_or(false);
            let _has_vol = r.get_bool();
            let _vol_writable = r.get_bool();
            let _ = r.skip_format_info();

            let app_name = proplist
                .get("application.name")
                .cloned()
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| name_opt.clone().unwrap_or_else(|| format!("Stream {index}")));
            let icon = proplist
                .get("application.icon_name")
                .or_else(|| proplist.get("media.icon_name"))
                .cloned()
                .unwrap_or_default();

            out.push(AudioStream {
                index,
                name: name_opt.unwrap_or_else(|| app_name.clone()),
                app_name,
                icon,
                sink_index,
                volume,
                muted,
                channels,
                corked,
            });
        }
        Ok(out)
    }

    pub fn set_sink_volume(&mut self, sink_name: Option<&str>, volume: f64) -> Result<(), String> {
        let st = self.read_state()?;
        let target = sink_name
            .filter(|s| !s.is_empty())
            .unwrap_or(st.default_sink.as_str());
        let ch = st
            .sinks
            .iter()
            .find(|s| s.name == target)
            .map(|s| s.channels)
            .unwrap_or(2);
        let raw = (volume.clamp(0.0, 1.5) * PA_VOLUME_NORM as f64).round() as u32;
        self.call(PA_COMMAND_SET_SINK_VOLUME, |w| {
            w.put_u32(PA_INVALID_INDEX);
            w.put_string(Some(target));
            w.put_cvolume(ch, raw);
        })?;
        Ok(())
    }

    pub fn set_sink_mute(&mut self, sink_name: Option<&str>, muted: Option<bool>) -> Result<(), String> {
        let st = self.read_state()?;
        let target = sink_name
            .filter(|s| !s.is_empty())
            .unwrap_or(st.default_sink.as_str());
        let cur_muted = st
            .sinks
            .iter()
            .find(|s| s.name == target)
            .map(|s| s.muted)
            .unwrap_or(st.sink_muted);
        let next = muted.unwrap_or(!cur_muted);
        self.call(PA_COMMAND_SET_SINK_MUTE, |w| {
            w.put_u32(PA_INVALID_INDEX);
            w.put_string(Some(target));
            w.put_bool(next);
        })?;
        Ok(())
    }

    pub fn set_source_volume(&mut self, source_name: Option<&str>, volume: f64) -> Result<(), String> {
        let st = self.read_state()?;
        let target = source_name
            .filter(|s| !s.is_empty())
            .unwrap_or(st.default_source.as_str());
        let ch = st
            .sources
            .iter()
            .find(|s| s.name == target)
            .map(|s| s.channels)
            .unwrap_or(1);
        let raw = (volume.clamp(0.0, 1.5) * PA_VOLUME_NORM as f64).round() as u32;
        self.call(PA_COMMAND_SET_SOURCE_VOLUME, |w| {
            w.put_u32(PA_INVALID_INDEX);
            w.put_string(Some(target));
            w.put_cvolume(ch, raw);
        })?;
        Ok(())
    }

    pub fn set_source_mute(&mut self, source_name: Option<&str>, muted: Option<bool>) -> Result<(), String> {
        let st = self.read_state()?;
        let target = source_name
            .filter(|s| !s.is_empty())
            .unwrap_or(st.default_source.as_str());
        let cur_muted = st
            .sources
            .iter()
            .find(|s| s.name == target)
            .map(|s| s.muted)
            .unwrap_or(st.source_muted);
        let next = muted.unwrap_or(!cur_muted);
        self.call(PA_COMMAND_SET_SOURCE_MUTE, |w| {
            w.put_u32(PA_INVALID_INDEX);
            w.put_string(Some(target));
            w.put_bool(next);
        })?;
        Ok(())
    }

    pub fn set_default_sink(&mut self, sink_name: &str) -> Result<(), String> {
        self.call(PA_COMMAND_SET_DEFAULT_SINK, |w| {
            w.put_string(Some(sink_name));
        })?;
        Ok(())
    }

    pub fn set_default_source(&mut self, source_name: &str) -> Result<(), String> {
        self.call(PA_COMMAND_SET_DEFAULT_SOURCE, |w| {
            w.put_string(Some(source_name));
        })?;
        Ok(())
    }

    pub fn set_stream_volume(&mut self, index: u32, volume: f64) -> Result<(), String> {
        let st = self.read_state()?;
        let ch = st
            .streams
            .iter()
            .find(|s| s.index == index)
            .map(|s| s.channels)
            .unwrap_or(2)
            .clamp(1, 32);
        let raw = ((volume.clamp(0.0, 1.5) * PA_VOLUME_NORM as f64).round() as u32).min(PA_VOLUME_MAX);
        self.call(PA_COMMAND_SET_SINK_INPUT_VOLUME, |w| {
            encode_set_stream_volume_args(w, index, ch, raw);
        })?;
        Ok(())
    }

    pub fn set_stream_mute(&mut self, index: u32, muted: Option<bool>) -> Result<(), String> {
        let st = self.read_state()?;
        let cur = st
            .streams
            .iter()
            .find(|s| s.index == index)
            .map(|s| s.muted)
            .unwrap_or(false);
        let next = muted.unwrap_or(!cur);
        self.call(PA_COMMAND_SET_SINK_INPUT_MUTE, |w| {
            encode_set_stream_mute_args(w, index, next);
        })?;
        Ok(())
    }

    pub fn move_stream(&mut self, index: u32, sink_name: &str) -> Result<(), String> {
        self.call(PA_COMMAND_MOVE_SINK_INPUT, |w| {
            encode_move_stream_by_name_args(w, index, sink_name);
        })?;
        Ok(())
    }

    pub fn move_stream_by_id(&mut self, index: u32, sink_id: u32) -> Result<(), String> {
        self.call(PA_COMMAND_MOVE_SINK_INPUT, |w| {
            encode_move_stream_by_index_args(w, index, sink_id);
        })?;
        Ok(())
    }
}

fn encode_set_stream_volume_args(w: &mut TagWriter, index: u32, channels: u8, raw_vol: u32) {
    w.put_u32(index);
    w.put_cvolume(channels.clamp(1, 32), raw_vol.min(PA_VOLUME_MAX));
}

fn encode_set_stream_mute_args(w: &mut TagWriter, index: u32, muted: bool) {
    w.put_u32(index);
    w.put_bool(muted);
}

fn encode_move_stream_by_name_args(w: &mut TagWriter, index: u32, sink_name: &str) {
    w.put_u32(index);
    w.put_u32(PA_INVALID_INDEX);
    w.put_string(Some(sink_name));
}

fn encode_move_stream_by_index_args(w: &mut TagWriter, index: u32, sink_id: u32) {
    w.put_u32(index);
    w.put_u32(sink_id);
    w.put_string(None);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn command_opcodes_match_pulse_native_protocol() {
        assert_eq!(PA_COMMAND_GET_SINK_INPUT_INFO_LIST, 30);
        assert_eq!(PA_COMMAND_SET_SINK_INPUT_VOLUME, 37);
        assert_eq!(PA_COMMAND_SET_DEFAULT_SINK, 44);
        assert_eq!(PA_COMMAND_SET_DEFAULT_SOURCE, 45);
        assert_eq!(PA_COMMAND_SUBSCRIBE_EVENT, 61);
        assert_eq!(PA_COMMAND_MOVE_SINK_INPUT, 67);
        assert_eq!(PA_COMMAND_SET_SINK_INPUT_MUTE, 69);
    }

    #[test]
    fn encodes_set_sink_input_volume_without_string_tag() {
        let mut w = TagWriter::new();
        encode_set_stream_volume_args(&mut w, 219, 2, PA_VOLUME_NORM);
        // u32(219): 'L' + 4 bytes; cvolume(2, 0x10000): 'v' + 2 + 8 bytes = 15 bytes total
        assert_eq!(w.buf.len(), 5 + 2 + 8);
        assert_eq!(w.buf[0], b'L');
        assert_eq!(&w.buf[1..5], &219u32.to_be_bytes());
        assert_eq!(w.buf[5], b'v');
        assert_eq!(w.buf[6], 2);
        assert_eq!(&w.buf[7..11], &PA_VOLUME_NORM.to_be_bytes());
        assert_eq!(&w.buf[11..15], &PA_VOLUME_NORM.to_be_bytes());
    }

    #[test]
    fn encodes_set_sink_input_mute_without_string_tag() {
        let mut w = TagWriter::new();
        encode_set_stream_mute_args(&mut w, 396, true);
        assert_eq!(w.buf.len(), 6);
        assert_eq!(w.buf[0], b'L');
        assert_eq!(&w.buf[1..5], &396u32.to_be_bytes());
        assert_eq!(w.buf[5], b'1');
    }

    #[test]
    fn encodes_move_sink_input_by_name_and_by_index() {
        let mut w_name = TagWriter::new();
        encode_move_stream_by_name_args(&mut w_name, 219, "alsa_output.test");
        let mut r = TagReader::new(&w_name.buf);
        assert_eq!(r.get_u32(), Some(219));
        assert_eq!(r.get_u32(), Some(PA_INVALID_INDEX));
        assert_eq!(r.get_string(), Some(Some("alsa_output.test".to_string())));
        assert_eq!(r.remaining(), 0);

        let mut w_idx = TagWriter::new();
        encode_move_stream_by_index_args(&mut w_idx, 219, 195);
        let mut r2 = TagReader::new(&w_idx.buf);
        assert_eq!(r2.get_u32(), Some(219));
        assert_eq!(r2.get_u32(), Some(195));
        assert_eq!(r2.get_string(), Some(None));
        assert_eq!(r2.remaining(), 0);
    }

    #[test]
    fn classifies_audio_backend_from_server_name() {
        assert_eq!(classify_audio_backend("PulseAudio (on PipeWire 1.2.7)"), "pipewire");
        assert_eq!(classify_audio_backend("pulseaudio"), "pulseaudio");
        assert_eq!(classify_audio_backend(""), "none");
    }
}
