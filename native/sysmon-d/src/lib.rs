mod discovery;
mod gpu;
mod net;
mod procs;
mod storage;

use serde::Serialize;
use std::collections::HashMap;
use std::ffi::CString;
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Condvar, Mutex};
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
    processes_enabled: bool,
    discovery_now: bool,
    storage_now: bool,
    shutdown: bool,
}

#[derive(Serialize)]
struct Snapshot {
    #[serde(rename = "type")]
    ev_type: &'static str,
    mode: &'static str,
    #[serde(rename = "uptimeSec")]
    uptime_sec: f64,
    cpu: CpuMetrics,
    mem: MemMetrics,
    net: net::NetFullMetrics,
    battery: BatteryMetrics,
    #[serde(skip_serializing_if = "Option::is_none")]
    disks: Option<Vec<DiskMetric>>,
    #[serde(rename = "diskIo", skip_serializing_if = "Option::is_none")]
    disk_io: Option<Vec<DiskIoMetric>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    temps: Option<Vec<TempMetric>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    gpus: Option<Vec<gpu::GpuMetric>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    processes: Option<Vec<procs::ProcessMetric>>,
}

#[derive(Serialize)]
struct CpuMetrics {
    usage: f64,
    #[serde(rename = "perCore", skip_serializing_if = "Option::is_none")]
    per_core: Option<Vec<f64>>,
    #[serde(rename = "freqMhz")]
    freq_mhz: Option<f64>,
    #[serde(rename = "maxFreqMhz", skip_serializing_if = "Option::is_none")]
    max_freq_mhz: Option<f64>,
    #[serde(rename = "perCoreFreqMhz", skip_serializing_if = "Option::is_none")]
    per_core_freq_mhz: Option<Vec<f64>>,
    #[serde(rename = "powerWatts", skip_serializing_if = "Option::is_none")]
    power_watts: Option<f64>,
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
struct DiskIoMetric {
    name: String,
    #[serde(rename = "readBytesPerSec")]
    read_bps: f64,
    #[serde(rename = "writeBytesPerSec")]
    write_bps: f64,
    #[serde(rename = "readIops")]
    read_iops: f64,
    #[serde(rename = "writeIops")]
    write_iops: f64,
    #[serde(rename = "busyPct")]
    busy_pct: f64,
}

#[derive(Clone, Copy)]
struct RawDiskStat {
    reads_completed: u64,
    sectors_read: u64,
    writes_completed: u64,
    sectors_written: u64,
    io_ms: u64,
}

#[derive(Serialize)]
struct TempMetric {
    path: String,
    label: String,
    #[serde(rename = "tempC")]
    temp_c: f64,
    chip: String,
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
    net_sampler: net::NetSampler,
    prev_diskstats: HashMap<String, RawDiskStat>,
    prev_diskstats_at: Option<Instant>,
    rapl_path: Option<PathBuf>,
    prev_rapl_uj: Option<(u64, Instant)>,
    hwmon_power_path: Option<PathBuf>,
    hwmon_sensors: Vec<HwmonEntry>,
    cpu_freq_paths: Vec<(usize, PathBuf)>,
    battery_path: Option<PathBuf>,
    gpu_sampler: gpu::GpuSampler,
    proc_sampler: procs::ProcessSampler,
}

impl Sampler {
    fn new() -> Self {
        let mut s = Self {
            prev_cpu_total: None,
            prev_cpu_cores: Vec::new(),
            net_sampler: net::NetSampler::new(),
            prev_diskstats: HashMap::new(),
            prev_diskstats_at: None,
            rapl_path: None,
            prev_rapl_uj: None,
            hwmon_power_path: None,
            hwmon_sensors: Vec::new(),
            cpu_freq_paths: Vec::new(),
            battery_path: None,
            gpu_sampler: gpu::GpuSampler::new(),
            proc_sampler: procs::ProcessSampler::new(),
        };
        s.discover_static();
        s
    }

    fn discover_static(&mut self) {
        // CPU frequency sysfs paths (sorted numerically by cpu index!)
        if let Ok(rd) = fs::read_dir("/sys/devices/system/cpu") {
            let mut paths: Vec<(usize, PathBuf)> = Vec::new();
            for entry in rd.flatten() {
                let name = entry.file_name();
                let s = name.to_string_lossy();
                if let Some(rest) = s.strip_prefix("cpu") {
                    if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
                        if let Ok(idx) = rest.parse::<usize>() {
                            let p = entry.path().join("cpufreq/scaling_cur_freq");
                            if p.is_file() {
                                paths.push((idx, p));
                            }
                        }
                    }
                }
            }
            paths.sort_by_key(|(idx, _)| *idx);
            self.cpu_freq_paths = paths;
        }

        // Readable RAPL package energy counter (gracefully None on EACCES)
        let rapl_pkg = PathBuf::from("/sys/class/powercap/intel-rapl:0/energy_uj");
        if fs::File::open(&rapl_pkg).is_ok() {
            self.rapl_path = Some(rapl_pkg);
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
                        } else if self.hwmon_power_path.is_none()
                            && is_cpu_chip
                            && fname.starts_with("power")
                            && fname.ends_with("_input")
                            && fs::File::open(f.path()).is_ok()
                        {
                            self.hwmon_power_path = Some(f.path());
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

        // Average & per-core CPU frequency (MHz)
        let mut freq_sum = 0.0;
        let mut freq_cnt = 0u32;
        let mut freq_max: Option<f64> = None;
        let mut per_core_freq = if full {
            Vec::with_capacity(self.cpu_freq_paths.len())
        } else {
            Vec::new()
        };
        for (_, p) in &self.cpu_freq_paths {
            let mhz = fs::read_to_string(p)
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok())
                .filter(|&khz| khz > 0.0)
                .map(|khz| round1(khz / 1000.0));
            if let Some(m) = mhz {
                freq_sum += m;
                freq_cnt += 1;
                freq_max = Some(freq_max.map_or(m, |cur| cur.max(m)));
                if full {
                    per_core_freq.push(m);
                }
            } else if full {
                per_core_freq.push(0.0);
            }
        }
        // Fallback to /proc/cpuinfo "cpu MHz" when cpufreq sysfs is unavailable
        if freq_cnt == 0 {
            if let Ok(info) = fs::read_to_string("/proc/cpuinfo") {
                for line in info.lines() {
                    if let Some((k, v)) = line.split_once(':') {
                        if k.trim() == "cpu MHz" {
                            if let Ok(m) = v.trim().parse::<f64>() {
                                if m > 0.0 {
                                    let r = round1(m);
                                    freq_sum += r;
                                    freq_cnt += 1;
                                    freq_max = Some(freq_max.map_or(r, |cur| cur.max(r)));
                                    if full {
                                        per_core_freq.push(r);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        let freq_mhz = if freq_cnt > 0 {
            Some(round1(freq_sum / freq_cnt as f64))
        } else {
            None
        };
        let per_core_freq_mhz = if full && !per_core_freq.is_empty() {
            Some(per_core_freq)
        } else {
            None
        };
        let power_watts = if full { self.read_cpu_power() } else { None };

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
            max_freq_mhz: if full { freq_max } else { None },
            per_core_freq_mhz,
            power_watts,
            load1: l1,
            load5: l5,
            load15: l15,
            temp_c,
            temp_label,
        }
    }

    fn read_cpu_power(&mut self) -> Option<f64> {
        if let Some(ref p) = self.rapl_path {
            if let Ok(raw) = fs::read_to_string(p) {
                if let Ok(uj) = raw.trim().parse::<u64>() {
                    let now = Instant::now();
                    let w = if let Some((prev_uj, prev_at)) = self.prev_rapl_uj {
                        let dt = now.duration_since(prev_at).as_secs_f64();
                        if dt > 0.05 && uj >= prev_uj {
                            Some(round2(((uj - prev_uj) as f64 / 1_000_000.0) / dt))
                        } else {
                            None
                        }
                    } else {
                        None
                    };
                    self.prev_rapl_uj = Some((uj, now));
                    if w.is_some() {
                        return w;
                    }
                }
            }
        }
        if let Some(ref p) = self.hwmon_power_path {
            if let Ok(raw) = fs::read_to_string(p) {
                if let Ok(uw) = raw.trim().parse::<u64>() {
                    return Some(round2(uw as f64 / 1_000_000.0));
                }
            }
        }
        None
    }

    fn read_disk_io(&mut self) -> Vec<DiskIoMetric> {
        let content = match fs::read_to_string("/proc/diskstats") {
            Ok(s) => s,
            Err(_) => return Vec::new(),
        };
        let cur = parse_proc_diskstats(&content);
        let now = Instant::now();
        let dt_sec = self
            .prev_diskstats_at
            .map(|t| now.duration_since(t).as_secs_f64())
            .unwrap_or(0.0);
        let mut out = Vec::new();
        for (name, st) in &cur {
            let (read_bps, write_bps, read_iops, write_iops, busy_pct) =
                if dt_sec > 0.05 {
                    if let Some(prev) = self.prev_diskstats.get(name) {
                        let dr_sec = st.sectors_read.saturating_sub(prev.sectors_read) as f64;
                        let dw_sec = st.sectors_written.saturating_sub(prev.sectors_written) as f64;
                        let dr_io = st.reads_completed.saturating_sub(prev.reads_completed) as f64;
                        let dw_io = st.writes_completed.saturating_sub(prev.writes_completed) as f64;
                        let d_ms = st.io_ms.saturating_sub(prev.io_ms) as f64;
                        (
                            round1((dr_sec * 512.0) / dt_sec),
                            round1((dw_sec * 512.0) / dt_sec),
                            round1(dr_io / dt_sec),
                            round1(dw_io / dt_sec),
                            round1((d_ms / (dt_sec * 10.0)).clamp(0.0, 100.0)),
                        )
                    } else {
                        (0.0, 0.0, 0.0, 0.0, 0.0)
                    }
                } else {
                    (0.0, 0.0, 0.0, 0.0, 0.0)
                };
            out.push(DiskIoMetric {
                name: name.clone(),
                read_bps,
                write_bps,
                read_iops,
                write_iops,
                busy_pct,
            });
        }
        self.prev_diskstats = cur;
        self.prev_diskstats_at = Some(now);
        out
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
                    path: s.path.to_string_lossy().into_owned(),
                    label: s.label.clone(),
                    temp_c: round1(c),
                    chip: s.chip.clone(),
                });
            }
        }
        out
    }

    fn collect(&mut self, mode: Mode, include_processes: bool) -> Snapshot {
        let full = mode == Mode::Full;
        let uptime_sec = round1(self.read_uptime());
        let cpu = self.read_cpu(full);
        let mem = self.read_mem();
        let net = self.net_sampler.collect(full);
        let battery = self.read_battery();
        let disks = if full { Some(self.read_disks()) } else { None };
        let disk_io = if full { Some(self.read_disk_io()) } else { None };
        let temps = if full { Some(self.read_temps()) } else { None };
        let gpus = if full { Some(self.gpu_sampler.collect()) } else { None };
        let processes = if full && include_processes {
            Some(self.proc_sampler.collect(mem.total_bytes, 60))
        } else {
            None
        };

        Snapshot {
            ev_type: "snapshot",
            mode: if full { "full" } else { "bar" },
            uptime_sec,
            cpu,
            mem,
            net,
            battery,
            disks,
            disk_io,
            temps,
            gpus,
            processes,
        }
    }
}

/// Pure parser for `/proc/diskstats` (returns whole-disk & zram/dm entries).
fn parse_proc_diskstats(text: &str) -> HashMap<String, RawDiskStat> {
    let mut out = HashMap::new();
    for line in text.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() < 14 {
            continue;
        }
        let name = parts[2];
        if name.starts_with("loop") || name.starts_with("ram") || name.starts_with("sr") {
            continue;
        }
        let reads_completed = parts[3].parse::<u64>().unwrap_or(0);
        let sectors_read = parts[5].parse::<u64>().unwrap_or(0);
        let writes_completed = parts[7].parse::<u64>().unwrap_or(0);
        let sectors_written = parts[9].parse::<u64>().unwrap_or(0);
        let io_ms = parts[12].parse::<u64>().unwrap_or(0);
        out.insert(
            name.to_string(),
            RawDiskStat {
                reads_completed,
                sectors_read,
                writes_completed,
                sectors_written,
                io_ms,
            },
        );
    }
    out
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

fn apply_control_cmd(st: &mut ControlState, cmd: &str) {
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
        Some("processes") => {
            if let Some(flag) = parts.next() {
                st.processes_enabled = matches!(flag, "on" | "true" | "1");
                if st.processes_enabled && !st.paused {
                    st.poll_now = true;
                }
            }
        }
        Some("discovery") => {
            st.discovery_now = true;
        }
        Some("storage") => {
            st.storage_now = true;
        }
        Some("quit") | Some("exit") => {
            st.shutdown = true;
        }
        _ => {}
    }
}

/// Embedded entry point for the unified `qsua daemon` multiplexer.
/// Starts strictly paused (0.0% CPU, zero wakeups until `resume`/`discovery`/`storage`).
pub fn run_embedded(
    rx: mpsc::Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    let ctrl = Arc::new((
        Mutex::new(ControlState {
            mode: Mode::Bar,
            interval_ms: 2500,
            paused: true,
            poll_now: false,
            processes_enabled: false,
            discovery_now: false,
            storage_now: false,
            shutdown: false,
        }),
        Condvar::new(),
    ));

    let ctrl_in = Arc::clone(&ctrl);
    let shut_in = Arc::clone(&shutdown);
    thread::spawn(move || {
        for line in rx {
            if shut_in.load(Ordering::Relaxed) {
                break;
            }
            let cmd = line.trim();
            if cmd.is_empty() {
                continue;
            }
            let (lock, cvar) = &*ctrl_in;
            if let Ok(mut st) = lock.lock() {
                apply_control_cmd(&mut st, cmd);
                cvar.notify_all();
            }
        }
        let (lock, cvar) = &*ctrl_in;
        if let Ok(mut st) = lock.lock() {
            st.shutdown = true;
            cvar.notify_all();
        }
    });

    let mut sampler = Sampler::new();
    let (lock, cvar) = &*ctrl;
    loop {
        let (mode, interval_ms, should_sample, include_procs, do_discovery, do_storage) = {
            let mut st = match lock.lock() {
                Ok(g) => g,
                Err(_) => break,
            };
            while !st.shutdown
                && !shutdown.load(Ordering::Relaxed)
                && st.paused
                && !st.poll_now
                && !st.discovery_now
                && !st.storage_now
            {
                st = match cvar.wait(st) {
                    Ok(g) => g,
                    Err(_) => return,
                };
            }
            if st.shutdown || shutdown.load(Ordering::Relaxed) {
                break;
            }
            let do_sample = !st.paused || st.poll_now;
            let do_disc = st.discovery_now;
            let do_stor = st.storage_now;
            st.poll_now = false;
            st.discovery_now = false;
            st.storage_now = false;
            (
                st.mode,
                st.interval_ms,
                do_sample,
                st.processes_enabled,
                do_disc,
                do_stor,
            )
        };

        if do_discovery {
            let disc = discovery::collect_discovery();
            emit(disc.to_string());
        }

        if do_storage {
            let stor = storage::collect_storage();
            emit(stor.to_string());
        }

        if should_sample {
            let snap = sampler.collect(mode, include_procs);
            if let Ok(json) = serde_json::to_string(&snap) {
                emit(json);
            }
        }

        let st = match lock.lock() {
            Ok(g) => g,
            Err(_) => break,
        };
        if st.shutdown || shutdown.load(Ordering::Relaxed) {
            break;
        }
        if !st.paused && !st.poll_now && !st.discovery_now && !st.storage_now {
            let _ = cvar.wait_timeout(st, Duration::from_millis(interval_ms));
        }
    }
}

pub fn run(args: &[String]) -> i32 {
    let mut init_mode = Mode::Bar;
    let mut init_interval = 1000u64;
    let mut init_paused = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--once-storage" => {
                println!("{}", storage::collect_storage());
                return 0;
            }
            "--once-discovery" => {
                println!("{}", discovery::collect_discovery());
                return 0;
            }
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
            processes_enabled: false,
            discovery_now: false,
            storage_now: false,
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
                            Some("processes") => {
                                if let Some(flag) = parts.next() {
                                    st.processes_enabled = matches!(flag, "on" | "true" | "1");
                                    if st.processes_enabled && !st.paused {
                                        st.poll_now = true;
                                    }
                                }
                            }
                            Some("discovery") => {
                                st.discovery_now = true;
                            }
                            Some("storage") => {
                                st.storage_now = true;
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
        let (mode, interval_ms, should_sample, include_procs, do_discovery, do_storage) = {
            let mut st = match lock.lock() {
                Ok(g) => g,
                Err(_) => break,
            };
            while !st.shutdown && st.paused && !st.poll_now && !st.discovery_now && !st.storage_now {
                st = match cvar.wait(st) {
                    Ok(g) => g,
                    Err(_) => return 0,
                };
            }
            if st.shutdown {
                break;
            }
            let do_sample = !st.paused || st.poll_now;
            let do_disc = st.discovery_now;
            let do_stor = st.storage_now;
            st.poll_now = false;
            st.discovery_now = false;
            st.storage_now = false;
            (st.mode, st.interval_ms, do_sample, st.processes_enabled, do_disc, do_stor)
        };

        if do_discovery {
            let disc = discovery::collect_discovery();
            if writeln!(out, "{disc}").is_err() || out.flush().is_err() {
                break;
            }
        }

        if do_storage {
            let stor = storage::collect_storage();
            if writeln!(out, "{stor}").is_err() || out.flush().is_err() {
                break;
            }
        }

        if should_sample {
            let snap = sampler.collect(mode, include_procs);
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
        if !st.paused && !st.poll_now && !st.discovery_now && !st.storage_now {
            let _ = cvar.wait_timeout(st, Duration::from_millis(interval_ms));
        }
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_diskstats_entries() {
        let sample = "\
 259       0 nvme0n1 1200 0 40960 150 800 0 20480 90 0 210 240 0 0 0 0
   7       0 loop0 10 0 20 1 0 0 0 0 0 1 1 0 0 0 0
 252       0 zram0 50 0 400 2 60 0 480 3 0 5 5 0 0 0 0
";
        let map = parse_proc_diskstats(sample);
        assert!(map.contains_key("nvme0n1"));
        assert!(map.contains_key("zram0"));
        assert!(!map.contains_key("loop0"));
        let nvme = &map["nvme0n1"];
        assert_eq!(nvme.reads_completed, 1200);
        assert_eq!(nvme.sectors_read, 40960);
        assert_eq!(nvme.writes_completed, 800);
        assert_eq!(nvme.sectors_written, 20480);
        assert_eq!(nvme.io_ms, 210);
    }
}
