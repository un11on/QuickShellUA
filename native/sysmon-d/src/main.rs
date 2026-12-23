use serde::Serialize;
use std::collections::HashMap;
use std::ffi::CString;
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Bar,
    Full,
}

struct ControlState {
    mode: Mode,
    interval_ms: u64,
    paused: bool,
    poll_now: bool,
    shutdown: bool,
}

#[derive(Serialize)]
struct Snapshot {
    mode: &'static str,
    #[serde(rename = "uptimeSec")]
    uptime_sec: f64,
    cpu: CpuMetrics,
    mem: MemMetrics,
    net: NetMetrics,
    battery: BatteryMetrics,
    #[serde(skip_serializing_if = "Option::is_none")]
    disks: Option<Vec<DiskMetric>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    temps: Option<Vec<TempMetric>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    gpus: Option<Vec<GpuMetric>>,
}

#[derive(Serialize)]
struct CpuMetrics {
    usage: f64,
    #[serde(rename = "perCore", skip_serializing_if = "Option::is_none")]
    per_core: Option<Vec<f64>>,
    #[serde(rename = "freqMhz")]
    freq_mhz: Option<f64>,
    load1: f64,
    load5: f64,
    load15: f64,
    #[serde(rename = "tempC")]
    temp_c: Option<f64>,
    #[serde(rename = "tempLabel")]
    temp_label: String,
}

#[derive(Serialize)]
struct MemMetrics {
    #[serde(rename = "totalBytes")]
    total_bytes: u64,
    #[serde(rename = "availableBytes")]
    available_bytes: u64,
    #[serde(rename = "usedBytes")]
    used_bytes: u64,
    usage: f64,
    #[serde(rename = "totalGiB")]
    total_gib: f64,
    #[serde(rename = "usedGiB")]
    used_gib: f64,
    #[serde(rename = "availableGiB")]
    available_gib: f64,
    #[serde(rename = "cacheGiB")]
    cache_gib: f64,
    #[serde(rename = "buffersGiB")]
    buffers_gib: f64,
    #[serde(rename = "sharedGiB")]
    shared_gib: f64,
    #[serde(rename = "swapTotalGiB")]
    swap_total_gib: f64,
    #[serde(rename = "swapUsedGiB")]
    swap_used_gib: f64,
    #[serde(rename = "swapUsage")]
    swap_usage: f64,
}

#[derive(Serialize)]
struct NetMetrics {
    iface: String,
    #[serde(rename = "rxBps")]
    rx_bps: f64,
    #[serde(rename = "txBps")]
    tx_bps: f64,
}

#[derive(Serialize)]
struct BatteryMetrics {
    present: bool,
    percent: f64,
    status: String,
    #[serde(rename = "powerWatts")]
    power_watts: Option<f64>,
}

#[derive(Serialize)]
struct DiskMetric {
    mount: String,
    device: String,
    #[serde(rename = "fsType")]
    fs_type: String,
    #[serde(rename = "totalBytes")]
    total_bytes: u64,
    #[serde(rename = "usedBytes")]
    used_bytes: u64,
    #[serde(rename = "availBytes")]
    avail_bytes: u64,
    usage: f64,
}

#[derive(Serialize)]
struct TempMetric {
    label: String,
    #[serde(rename = "tempC")]
    temp_c: f64,
    chip: String,
}

#[derive(Serialize)]
struct GpuMetric {
    #[serde(rename = "cardId")]
    card_id: String,
    vendor: String,
    #[serde(rename = "busId")]
    bus_id: String,
    #[serde(rename = "runtimeStatus")]
    runtime_status: String,
    sleeping: bool,
    #[serde(rename = "busyPct")]
    busy_pct: Option<f64>,
    #[serde(rename = "tempC")]
    temp_c: Option<f64>,
}

#[derive(Clone, Copy)]
struct CpuTimes {
    idle: u64,
    total: u64,
}

struct HwmonEntry {
    chip: String,
    label: String,
    path: PathBuf,
    is_cpu: bool,
}

struct Sampler {
    prev_cpu_total: Option<CpuTimes>,
    prev_cpu_cores: Vec<CpuTimes>,
    prev_net: HashMap<String, (u64, u64)>,
    prev_net_at: Option<Instant>,
    hwmon_sensors: Vec<HwmonEntry>,
    cpu_freq_paths: Vec<PathBuf>,
    battery_path: Option<PathBuf>,
}

impl Sampler {
    fn new() -> Self {
        let mut s = Self {
            prev_cpu_total: None,
            prev_cpu_cores: Vec::new(),
            prev_net: HashMap::new(),
            prev_net_at: None,
            hwmon_sensors: Vec::new(),
            cpu_freq_paths: Vec::new(),
            battery_path: None,
        };
        s.discover_static();
        s
    }

    fn discover_static(&mut self) {
        // CPU frequency sysfs paths
        if let Ok(rd) = fs::read_dir("/sys/devices/system/cpu") {
            let mut paths = Vec::new();
            for entry in rd.flatten() {
                let name = entry.file_name();
                let s = name.to_string_lossy();
                if let Some(rest) = s.strip_prefix("cpu") {
                    if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
                        let p = entry.path().join("cpufreq/scaling_cur_freq");
                        if p.is_file() {
                            paths.push(p);
                        }
                    }
                }
            }
            paths.sort();
            self.cpu_freq_paths = paths;
        }

        // Hwmon auto-discovery (no hardcoded hwmonN indices)
        if let Ok(rd) = fs::read_dir("/sys/class/hwmon") {
            let mut sensors = Vec::new();
            for entry in rd.flatten() {
                let dir = entry.path();
                let chip = fs::read_to_string(dir.join("name"))
                    .unwrap_or_default()
                    .trim()
                    .to_string();
                if chip.is_empty() {
                    continue;
                }
                let chip_low = chip.to_ascii_lowercase();
                let is_cpu_chip = matches!(
                    chip_low.as_str(),
                    "coretemp" | "k10temp" | "zenpower" | "cpu_thermal" | "acpitz"
                );
                if let Ok(files) = fs::read_dir(&dir) {
                    for f in files.flatten() {
                        let fname = f.file_name().to_string_lossy().into_owned();
                        if fname.starts_with("temp") && fname.ends_with("_input") {
                            let prefix = &fname[..fname.len() - "_input".len()];
                            let label_path = dir.join(format!("{prefix}_label"));
                            let label = fs::read_to_string(&label_path)
                                .ok()
                                .map(|v| v.trim().to_string())
                                .filter(|v| !v.is_empty())
                                .unwrap_or_else(|| format!("{chip} {prefix}"));
                            let label_low = label.to_ascii_lowercase();
                            let is_cpu = is_cpu_chip
                                || label_low.contains("package")
                                || label_low.contains("tctl")
                                || label_low.contains("tdie");
                            sensors.push(HwmonEntry {
                                chip: chip.clone(),
                                label,
                                path: f.path(),
                                is_cpu,
                            });
                        }
                    }
                }
            }
            // Prefer coretemp/k10temp/zenpower Package/Tctl first
            sensors.sort_by_key(|e| {
                let c = e.chip.to_ascii_lowercase();
                let l = e.label.to_ascii_lowercase();
                let prio = if (c == "coretemp" || c == "k10temp" || c == "zenpower")
                    && (l.contains("package") || l.contains("tctl") || l.contains("tdie"))
                {
                    0
                } else if c == "coretemp" || c == "k10temp" || c == "zenpower" {
                    1
                } else if c == "acpitz" {
                    2
                } else {
                    3
                };
                (prio, e.chip.clone(), e.label.clone())
            });
            self.hwmon_sensors = sensors;
        }

        // Battery auto-discovery
        if let Ok(rd) = fs::read_dir("/sys/class/power_supply") {
            let mut bats: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.file_name()
                        .and_then(|n| n.to_str())
                        .map(|n| n.starts_with("BAT"))
                        .unwrap_or(false)
                })
                .collect();
            bats.sort();
            self.battery_path = bats.into_iter().next();
        }
    }

    fn read_uptime(&self) -> f64 {
        fs::read_to_string("/proc/uptime")
            .ok()
            .and_then(|s| s.split_whitespace().next()?.parse::<f64>().ok())
            .unwrap_or(0.0)
    }

    fn read_cpu(&mut self, full: bool) -> CpuMetrics {
        let mut total_usage = 0.0;
        let mut per_core = if full { Some(Vec::new()) } else { None };

        if let Ok(content) = fs::read_to_string("/proc/stat") {
            let mut new_cores = Vec::new();
            for line in content.lines() {
                if let Some(rest) = line.strip_prefix("cpu ") {
                    if let Some(cur) = parse_cpu_times(rest) {
                        if let Some(prev) = self.prev_cpu_total {
                            total_usage = calc_cpu_delta(prev, cur);
                        }
                        self.prev_cpu_total = Some(cur);
                    }
                } else if full && line.starts_with("cpu") {
                    let mut parts = line.split_whitespace();
                    if let Some(tag) = parts.next() {
                        if tag.len() > 3 && tag[3..].chars().all(|c| c.is_ascii_digit()) {
                            let rest = &line[tag.len()..];
                            if let Some(cur) = parse_cpu_times(rest) {
                                new_cores.push(cur);
                            }
                        }
                    }
                } else if !line.starts_with("cpu") {
                    break;
                }
            }
            if full {
                let mut usages = Vec::with_capacity(new_cores.len());
                for (i, cur) in new_cores.iter().enumerate() {
                    let u = self
                        .prev_cpu_cores
                        .get(i)
                        .map(|prev| calc_cpu_delta(*prev, *cur))
                        .unwrap_or(0.0);
                    usages.push(round4(u));
                }
                self.prev_cpu_cores = new_cores;
                per_core = Some(usages);
            }
        }

        // Average CPU frequency (MHz)
        let mut freq_sum = 0.0;
        let mut freq_cnt = 0u32;
        for p in &self.cpu_freq_paths {
            if let Ok(s) = fs::read_to_string(p) {
                if let Ok(khz) = s.trim().parse::<f64>() {
                    if khz > 0.0 {
                        freq_sum += khz / 1000.0;
                        freq_cnt += 1;
                    }
                }
            }
        }
        let freq_mhz = if freq_cnt > 0 {
            Some(round1(freq_sum / freq_cnt as f64))
        } else {
            None
        };

        // Loadavg
        let (mut l1, mut l5, mut l15) = (0.0, 0.0, 0.0);
        if let Ok(s) = fs::read_to_string("/proc/loadavg") {
            let mut it = s.split_whitespace();
            l1 = it.next().and_then(|v| v.parse().ok()).unwrap_or(0.0);
            l5 = it.next().and_then(|v| v.parse().ok()).unwrap_or(0.0);
            l15 = it.next().and_then(|v| v.parse().ok()).unwrap_or(0.0);
        }

        // Primary CPU temperature
        let mut temp_c = None;
        let mut temp_label = String::new();
        for s in &self.hwmon_sensors {
            if s.is_cpu {
                if let Some(c) = read_hwmon_temp(&s.path) {
                    temp_c = Some(round1(c));
                    temp_label = s.label.clone();
                    break;
                }
            }
        }

        CpuMetrics {
            usage: round4(total_usage),
            per_core,
            freq_mhz,
            load1: l1,
            load5: l5,
            load15: l15,
            temp_c,
            temp_label,
        }
    }

    fn read_mem(&self) -> MemMetrics {
        let mut mem_total_kb = 0u64;
        let mut mem_avail_kb = 0u64;
        let mut mem_free_kb = 0u64;
        let mut buffers_kb = 0u64;
        let mut cached_kb = 0u64;
        let mut sreclaim_kb = 0u64;
        let mut shmem_kb = 0u64;
        let mut swap_total_kb = 0u64;
        let mut swap_free_kb = 0u64;

        if let Ok(content) = fs::read_to_string("/proc/meminfo") {
            for line in content.lines() {
                let mut parts = line.split_whitespace();
                let key = match parts.next() {
                    Some(k) => k,
                    None => continue,
                };
                let val = parts.next().and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
                match key {
                    "MemTotal:" => mem_total_kb = val,
                    "MemAvailable:" => mem_avail_kb = val,
                    "MemFree:" => mem_free_kb = val,
                    "Buffers:" => buffers_kb = val,
                    "Cached:" => cached_kb = val,
                    "SReclaimable:" => sreclaim_kb = val,
                    "Shmem:" => shmem_kb = val,
                    "SwapTotal:" => swap_total_kb = val,
                    "SwapFree:" => swap_free_kb = val,
                    _ => {}
                }
            }
        }

        let avail_kb = if mem_avail_kb > 0 {
            mem_avail_kb
        } else {
            mem_free_kb.saturating_add(buffers_kb).saturating_add(cached_kb)
        };
        let used_kb = mem_total_kb.saturating_sub(avail_kb);
        let swap_used_kb = swap_total_kb.saturating_sub(swap_free_kb);

        let gib = 1024.0 * 1024.0;
        let usage = if mem_total_kb > 0 {
            (used_kb as f64 / mem_total_kb as f64).clamp(0.0, 1.0)
        } else {
            0.0
        };
        let swap_usage = if swap_total_kb > 0 {
            (swap_used_kb as f64 / swap_total_kb as f64).clamp(0.0, 1.0)
        } else {
            0.0
        };

        MemMetrics {
            total_bytes: mem_total_kb * 1024,
            available_bytes: avail_kb * 1024,
            used_bytes: used_kb * 1024,
            usage: round4(usage),
            total_gib: round2(mem_total_kb as f64 / gib),
            used_gib: round2(used_kb as f64 / gib),
            available_gib: round2(avail_kb as f64 / gib),
            cache_gib: round2((cached_kb + sreclaim_kb) as f64 / gib),
            buffers_gib: round2(buffers_kb as f64 / gib),
            shared_gib: round2(shmem_kb as f64 / gib),
            swap_total_gib: round2(swap_total_kb as f64 / gib),
            swap_used_gib: round2(swap_used_kb as f64 / gib),
            swap_usage: round4(swap_usage),
        }
    }

    fn read_net(&mut self) -> NetMetrics {
        let now = Instant::now();
        let dt = self
            .prev_net_at
            .map(|t| now.duration_since(t).as_secs_f64())
            .unwrap_or(0.0);

        let mut cur_map = HashMap::new();
        let mut best_iface = String::new();
        let mut best_sum = -1.0f64;
        let mut total_rx = 0.0f64;
        let mut total_tx = 0.0f64;

        if let Ok(content) = fs::read_to_string("/proc/net/dev") {
            for line in content.lines().skip(2) {
                let (iface_raw, rest) = match line.split_once(':') {
                    Some(pair) => pair,
                    None => continue,
                };
                let iface = iface_raw.trim();
                if is_virtual_iface(iface) {
                    continue;
                }
                let cols: Vec<&str> = rest.split_whitespace().collect();
                if cols.len() < 9 {
                    continue;
                }
                let rx: u64 = cols[0].parse().unwrap_or(0);
                let tx: u64 = cols[8].parse().unwrap_or(0);
                cur_map.insert(iface.to_string(), (rx, tx));

                if dt > 0.05 {
                    if let Some(&(prx, ptx)) = self.prev_net.get(iface) {
                        let drx = rx.saturating_sub(prx) as f64 / dt;
                        let dtx = tx.saturating_sub(ptx) as f64 / dt;
                        total_rx += drx;
                        total_tx += dtx;
                        if drx + dtx > best_sum {
                            best_sum = drx + dtx;
                            best_iface = iface.to_string();
                        }
                    }
                } else if best_iface.is_empty() {
                    best_iface = iface.to_string();
                }
            }
        }

        self.prev_net = cur_map;
        self.prev_net_at = Some(now);

        NetMetrics {
            iface: best_iface,
            rx_bps: round1(total_rx),
            tx_bps: round1(total_tx),
        }
    }

    fn read_battery(&self) -> BatteryMetrics {
        let dir = match &self.battery_path {
            Some(p) if p.is_dir() => p,
            _ => {
                return BatteryMetrics {
                    present: false,
                    percent: 0.0,
                    status: String::new(),
                    power_watts: None,
                }
            }
        };

        let percent = fs::read_to_string(dir.join("capacity"))
            .ok()
            .and_then(|s| s.trim().parse::<f64>().ok())
            .unwrap_or(0.0);
        let status = fs::read_to_string(dir.join("status"))
            .unwrap_or_default()
            .trim()
            .to_string();

        let power_watts = fs::read_to_string(dir.join("power_now"))
            .ok()
            .and_then(|s| s.trim().parse::<f64>().ok())
            .map(|uw| round2(uw / 1_000_000.0))
            .or_else(|| {
                let curr = fs::read_to_string(dir.join("current_now"))
                    .ok()?
                    .trim()
                    .parse::<f64>()
                    .ok()?;
                let volt = fs::read_to_string(dir.join("voltage_now"))
                    .ok()?
                    .trim()
                    .parse::<f64>()
                    .ok()?;
                Some(round2((curr * volt) / 1e12))
            });

        BatteryMetrics {
            present: true,
            percent,
            status,
            power_watts,
        }
    }

    fn read_disks(&self) -> Vec<DiskMetric> {
        let mut out = Vec::new();
        let mut seen_devs = HashMap::new();
        let content = match fs::read_to_string("/proc/mounts") {
            Ok(c) => c,
            Err(_) => return out,
        };
        for line in content.lines() {
            let mut parts = line.split_whitespace();
            let dev = match parts.next() {
                Some(d) => d,
                None => continue,
            };
            let mount = match parts.next() {
                Some(m) => m,
                None => continue,
            };
            let fs_type = match parts.next() {
                Some(t) => t,
                None => continue,
            };
            if !dev.starts_with("/dev/") || dev.starts_with("/dev/loop") {
                continue;
            }
            if matches!(fs_type, "squashfs" | "tmpfs" | "devtmpfs" | "overlay" | "iso9660") {
                continue;
            }
            let mount_unescaped = mount.replace("\\040", " ");
            if mount_unescaped.starts_with("/boot") || mount_unescaped.starts_with("/efi") {
                continue;
            }
            // Keep first mount per device (prefer "/" if present)
            if seen_devs.contains_key(dev) && mount_unescaped != "/" {
                continue;
            }
            if let Some((total, avail)) = statvfs_bytes(&mount_unescaped) {
                if total == 0 {
                    continue;
                }
                let used = total.saturating_sub(avail);
                let usage = (used as f64 / total as f64).clamp(0.0, 1.0);
                seen_devs.insert(dev.to_string(), out.len());
                out.push(DiskMetric {
                    mount: mount_unescaped,
                    device: dev.to_string(),
                    fs_type: fs_type.to_string(),
                    total_bytes: total,
                    used_bytes: used,
                    avail_bytes: avail,
                    usage: round4(usage),
                });
            }
        }
        out.sort_by(|a, b| {
            let ar = if a.mount == "/" { 0 } else { 1 };
            let br = if b.mount == "/" { 0 } else { 1 };
            (ar, &a.mount).cmp(&(br, &b.mount))
        });
        out
    }

    fn read_temps(&self) -> Vec<TempMetric> {
        let mut out = Vec::new();
        for s in &self.hwmon_sensors {
            if let Some(c) = read_hwmon_temp(&s.path) {
                out.push(TempMetric {
                    label: s.label.clone(),
                    temp_c: round1(c),
                    chip: s.chip.clone(),
                });
            }
        }
        out
    }

    fn read_gpus(&self) -> Vec<GpuMetric> {
        let mut out = Vec::new();
        let rd = match fs::read_dir("/sys/class/drm") {
            Ok(r) => r,
            Err(_) => return out,
        };
        let mut cards: Vec<String> = rd
            .flatten()
            .filter_map(|e| {
                let n = e.file_name().to_string_lossy().into_owned();
                if n.starts_with("card") && n[4..].chars().all(|c| c.is_ascii_digit()) {
                    Some(n)
                } else {
                    None
                }
            })
            .collect();
        cards.sort();

        for card_id in cards {
            let dev = Path::new("/sys/class/drm").join(&card_id).join("device");
            if !dev.is_dir() {
                continue;
            }
            let vendor_hex = fs::read_to_string(dev.join("vendor"))
                .unwrap_or_default()
                .trim()
                .to_ascii_lowercase();
            let vendor = match vendor_hex.as_str() {
                "0x10de" => "nvidia",
                "0x8086" => "intel",
                "0x1002" => "amd",
                _ => "other",
            }
            .to_string();

            let bus_id = fs::read_link(&dev)
                .ok()
                .and_then(|p| p.file_name().map(|n| n.to_string_lossy().into_owned()))
                .unwrap_or_default();

            // Read PCI runtime_status first — never wake a suspended dGPU!
            let runtime_status = fs::read_to_string(dev.join("power/runtime_status"))
                .unwrap_or_default()
                .trim()
                .to_ascii_lowercase();
            let sleeping = runtime_status == "suspended";

            let mut busy_pct = None;
            let mut temp_c = None;

            if !sleeping && vendor != "nvidia" {
                if let Ok(s) = fs::read_to_string(dev.join("gpu_busy_percent")) {
                    if let Ok(v) = s.trim().parse::<f64>() {
                        busy_pct = Some(v.clamp(0.0, 100.0));
                    }
                }
                if let Ok(hrd) = fs::read_dir(dev.join("hwmon")) {
                    for h in hrd.flatten() {
                        if let Some(c) = read_hwmon_temp(&h.path().join("temp1_input")) {
                            temp_c = Some(round1(c));
                            break;
                        }
                    }
                }
            }

            out.push(GpuMetric {
                card_id,
                vendor,
                bus_id,
                runtime_status,
                sleeping,
                busy_pct,
                temp_c,
            });
        }
        out
    }

    fn collect(&mut self, mode: Mode) -> Snapshot {
        let full = mode == Mode::Full;
        let uptime_sec = round1(self.read_uptime());
        let cpu = self.read_cpu(full);
        let mem = self.read_mem();
        let net = self.read_net();
        let battery = self.read_battery();
        let disks = if full { Some(self.read_disks()) } else { None };
        let temps = if full { Some(self.read_temps()) } else { None };
        let gpus = if full { Some(self.read_gpus()) } else { None };

        Snapshot {
            mode: if full { "full" } else { "bar" },
            uptime_sec,
            cpu,
            mem,
            net,
            battery,
            disks,
            temps,
            gpus,
        }
    }
}

fn parse_cpu_times(rest: &str) -> Option<CpuTimes> {
    let mut vals = [0u64; 10];
    let mut n = 0;
    for tok in rest.split_whitespace().take(10) {
        vals[n] = tok.parse().ok()?;
        n += 1;
    }
    if n < 4 {
        return None;
    }
    let idle = vals[3].saturating_add(vals[4]); // idle + iowait
    let total: u64 = vals[..n].iter().sum();
    Some(CpuTimes { idle, total })
}

fn calc_cpu_delta(prev: CpuTimes, cur: CpuTimes) -> f64 {
    let dt = cur.total.saturating_sub(prev.total);
    if dt == 0 {
        return 0.0;
    }
    let di = cur.idle.saturating_sub(prev.idle);
    let busy = dt.saturating_sub(di);
    (busy as f64 / dt as f64).clamp(0.0, 1.0)
}

fn read_hwmon_temp(path: &Path) -> Option<f64> {
    let raw = fs::read_to_string(path).ok()?;
    let milli: f64 = raw.trim().parse().ok()?;
    let c = milli / 1000.0;
    if c > -40.0 && c < 150.0 {
        Some(c)
    } else {
        None
    }
}

fn is_virtual_iface(name: &str) -> bool {
    name == "lo"
        || name.starts_with("docker")
        || name.starts_with("veth")
        || name.starts_with("br-")
        || name.starts_with("virbr")
        || name.starts_with("cni")
        || name.starts_with("podman")
        || name.starts_with("tailscale")
        || name.starts_with("wg")
}

fn statvfs_bytes(mount: &str) -> Option<(u64, u64)> {
    let cpath = CString::new(mount).ok()?;
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    let rc = unsafe { libc::statvfs(cpath.as_ptr(), &mut st) };
    if rc != 0 {
        return None;
    }
    let frsize = if st.f_frsize > 0 { st.f_frsize } else { st.f_bsize } as u64;
    let total = (st.f_blocks as u64).saturating_mul(frsize);
    let avail = (st.f_bavail as u64).saturating_mul(frsize);
    Some((total, avail))
}

fn round1(v: f64) -> f64 {
    (v * 10.0).round() / 10.0
}
fn round2(v: f64) -> f64 {
    (v * 100.0).round() / 100.0
}
fn round4(v: f64) -> f64 {
    (v * 10000.0).round() / 10000.0
}

fn main() {
    let mut init_mode = Mode::Bar;
    let mut init_interval = 1000u64;
    let mut init_paused = false;

    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--mode" => {
                i += 1;
                if i < args.len() && args[i] == "full" {
                    init_mode = Mode::Full;
                }
            }
            "--interval" => {
                i += 1;
                if i < args.len() {
                    if let Ok(ms) = args[i].parse::<u64>() {
                        init_interval = ms.clamp(250, 60_000);
                    }
                }
            }
            "--paused" => {
                init_paused = true;
            }
            _ => {}
        }
        i += 1;
    }

    let ctrl = Arc::new((
        Mutex::new(ControlState {
            mode: init_mode,
            interval_ms: init_interval,
            paused: init_paused,
            poll_now: false,
            shutdown: false,
        }),
        Condvar::new(),
    ));

    // Dedicated stdin listener thread: 0% CPU while blocked on read_line,
    // cleanly terminates the daemon on EOF.
    let ctrl_in = Arc::clone(&ctrl);
    thread::spawn(move || {
        let stdin = io::stdin();
        let mut handle = stdin.lock();
        let mut line = String::new();
        loop {
            line.clear();
            match handle.read_line(&mut line) {
                Ok(0) | Err(_) => {
                    let (lock, cvar) = &*ctrl_in;
                    if let Ok(mut st) = lock.lock() {
                        st.shutdown = true;
                        cvar.notify_all();
                    }
                    break;
                }
                Ok(_) => {
                    let cmd = line.trim();
                    if cmd.is_empty() {
                        continue;
                    }
                    let (lock, cvar) = &*ctrl_in;
                    if let Ok(mut st) = lock.lock() {
                        let mut parts = cmd.split_whitespace();
                        match parts.next() {
                            Some("pause") => {
                                st.paused = true;
                            }
                            Some("resume") => {
                                st.paused = false;
                                st.poll_now = true;
                            }
                            Some("poll") => {
                                st.poll_now = true;
                            }
                            Some("mode") => {
                                if let Some(m) = parts.next() {
                                    st.mode = if m == "full" { Mode::Full } else { Mode::Bar };
                                    if !st.paused {
                                        st.poll_now = true;
                                    }
                                }
                            }
                            Some("interval") => {
                                if let Some(ms_str) = parts.next() {
                                    if let Ok(ms) = ms_str.parse::<u64>() {
                                        st.interval_ms = ms.clamp(250, 60_000);
                                    }
                                }
                            }
                            Some("quit") | Some("exit") => {
                                st.shutdown = true;
                            }
                            _ => {}
                        }
                        cvar.notify_all();
                    }
                }
            }
        }
    });

    let mut sampler = Sampler::new();
    let stdout = io::stdout();
    let mut out = stdout.lock();

    let (lock, cvar) = &*ctrl;
    loop {
        let (mode, interval_ms, should_sample) = {
            let mut st = match lock.lock() {
                Ok(g) => g,
                Err(_) => break,
            };
            while !st.shutdown && st.paused && !st.poll_now {
                st = match cvar.wait(st) {
                    Ok(g) => g,
                    Err(_) => return,
                };
            }
            if st.shutdown {
                break;
            }
            let do_sample = !st.paused || st.poll_now;
            st.poll_now = false;
            (st.mode, st.interval_ms, do_sample)
        };

        if should_sample {
            let snap = sampler.collect(mode);
            if let Ok(json) = serde_json::to_string(&snap) {
                if writeln!(out, "{json}").is_err() || out.flush().is_err() {
                    break;
                }
            }
        }

        let st = match lock.lock() {
            Ok(g) => g,
            Err(_) => break,
        };
        if st.shutdown {
            break;
        }
        if !st.paused && !st.poll_now {
            let _ = cvar.wait_timeout(st, Duration::from_millis(interval_ms));
        }
    }
}
