use serde_json::{json, Value as JsonValue};
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::Path;

#[derive(Debug, Default)]
pub struct CpuInfoParsed {
    pub model: String,
    pub vendor: String,
    pub flags: String,
    pub logical_count: usize,
}

/// Pure parser for `/proc/cpuinfo`.
pub fn parse_cpuinfo(text: &str) -> CpuInfoParsed {
    let mut out = CpuInfoParsed::default();
    for line in text.lines() {
        if let Some((k, v)) = line.split_once(':') {
            let key = k.trim();
            let val = v.trim();
            match key {
                "processor" => out.logical_count += 1,
                "model name" if out.model.is_empty() => out.model = val.to_string(),
                "vendor_id" if out.vendor.is_empty() => out.vendor = val.to_string(),
                "flags" | "Features" if out.flags.is_empty() => out.flags = val.to_string(),
                _ => {}
            }
        }
    }
    out
}

/// Pure parser for Linux sysfs CPU list format (e.g. `"0-7"`, `"0,2,4-7"`, `"8-23"`).
pub fn parse_cpulist(text: &str) -> Vec<usize> {
    let mut out = Vec::new();
    for part in text.trim().split(',') {
        let p = part.trim();
        if p.is_empty() {
            continue;
        }
        if let Some((a, b)) = p.split_once('-') {
            if let (Ok(start), Ok(end)) = (a.trim().parse::<usize>(), b.trim().parse::<usize>()) {
                if start <= end && end - start <= 4096 {
                    out.extend(start..=end);
                }
            }
        } else if let Ok(v) = p.parse::<usize>() {
            out.push(v);
        }
    }
    out.sort_unstable();
    out.dedup();
    out
}

/// Pure parser for `/sys/devices/system/cpu/intel_pstate/no_turbo` (`"0"` => boost enabled).
pub fn parse_intel_no_turbo(raw: &str) -> Option<bool> {
    match raw.trim() {
        "0" => Some(true),
        "1" => Some(false),
        _ => None,
    }
}

/// Classify a temperature sensor into `(is_primary_cpu, is_cpu_sensor, sensor_kind)`.
pub fn classify_temp_sensor(chip: &str, label: &str) -> (bool, bool, &'static str) {
    let c = chip.to_lowercase();
    let l = label.to_lowercase();
    let is_cpu_chip = matches!(
        c.as_str(),
        "coretemp" | "k10temp" | "zenpower" | "cpu_thermal" | "x86_pkg_temp" | "acpitz"
    ) || c.starts_with("thinkpad");

    if l.contains("package") || l == "tctl" || l == "tdie" || c == "x86_pkg_temp" {
        return (true, true, "package");
    }
    if l.starts_with("core ") || l.starts_with("core#") || l.contains("tccd") {
        return (false, true, "core");
    }
    if is_cpu_chip {
        let primary = matches!(c.as_str(), "k10temp" | "zenpower" | "coretemp" | "cpu_thermal");
        return (primary, true, "package");
    }
    (false, false, "other")
}

fn read_u64(path: &Path) -> Option<u64> {
    fs::read_to_string(path).ok()?.trim().parse::<u64>().ok()
}

fn read_str(path: &Path) -> String {
    fs::read_to_string(path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

fn read_milli_c(path: &Path) -> Option<f64> {
    let raw = fs::read_to_string(path).ok()?;
    let val: f64 = raw.trim().parse().ok()?;
    let c = val / 1000.0;
    if c > -40.0 && c < 150.0 {
        Some((c * 10.0).round() / 10.0)
    } else {
        None
    }
}

fn collect_boost_state() -> JsonValue {
    let intel_dir = Path::new("/sys/devices/system/cpu/intel_pstate");
    if intel_dir.is_dir() {
        let no_turbo = read_str(&intel_dir.join("no_turbo"));
        let enabled = parse_intel_no_turbo(&no_turbo);
        let status = read_str(&intel_dir.join("status"));
        let hwp = read_str(&intel_dir.join("hwp_dynamic_boost"));
        let max_perf = read_u64(&intel_dir.join("max_perf_pct"));
        let min_perf = read_u64(&intel_dir.join("min_perf_pct"));
        return json!({
            "enabled": enabled,
            "source": "intel_pstate",
            "intelStatus": status,
            "hwpDynamicBoost": hwp,
            "amdPstateStatus": "",
            "maxPerfPct": max_perf,
            "minPerfPct": min_perf,
        });
    }
    let boost_path = Path::new("/sys/devices/system/cpu/cpufreq/boost");
    if boost_path.is_file() {
        let val = read_str(boost_path);
        let enabled = match val.as_str() {
            "1" => Some(true),
            "0" => Some(false),
            _ => None,
        };
        let amd_status = read_str(Path::new("/sys/devices/system/cpu/amd_pstate/status"));
        return json!({
            "enabled": enabled,
            "source": if amd_status.is_empty() { "cpufreq" } else { "amd_pstate" },
            "intelStatus": "",
            "hwpDynamicBoost": "",
            "amdPstateStatus": amd_status,
            "maxPerfPct": JsonValue::Null,
            "minPerfPct": JsonValue::Null,
        });
    }
    json!({
        "enabled": JsonValue::Null,
        "source": "",
        "intelStatus": "",
        "hwpDynamicBoost": "",
        "amdPstateStatus": "",
        "maxPerfPct": JsonValue::Null,
        "minPerfPct": JsonValue::Null,
    })
}

fn collect_freq_policies() -> Vec<JsonValue> {
    let mut entries: Vec<(usize, String, std::path::PathBuf)> = Vec::new();
    let base = Path::new("/sys/devices/system/cpu/cpufreq");
    if let Ok(rd) = fs::read_dir(base) {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if let Some(rest) = name.strip_prefix("policy") {
                if let Ok(idx) = rest.parse::<usize>() {
                    entries.push((idx, name, e.path()));
                }
            }
        }
    }
    entries.sort_by_key(|(idx, _, _)| *idx);

    let mut out = Vec::with_capacity(entries.len());
    for (_, key, dir) in entries {
        let cpus = parse_cpulist(&read_str(&dir.join("related_cpus")));
        let cpus = if cpus.is_empty() {
            parse_cpulist(&read_str(&dir.join("affected_cpus")))
        } else {
            cpus
        };
        let driver = read_str(&dir.join("scaling_driver"));
        let governor = read_str(&dir.join("scaling_governor"));
        let avail_govs: Vec<String> = read_str(&dir.join("scaling_available_governors"))
            .split_whitespace()
            .map(String::from)
            .collect();
        let epp = read_str(&dir.join("energy_performance_preference"));
        let cur_path = dir.join("scaling_cur_freq");
        let cur_mhz = read_u64(&cur_path).map(|k| (k as f64 / 1000.0).round());
        let min_mhz = read_u64(&dir.join("cpuinfo_min_freq")).map(|k| (k as f64 / 1000.0).round());
        let max_mhz = read_u64(&dir.join("cpuinfo_max_freq")).map(|k| (k as f64 / 1000.0).round());
        let scaling_min_mhz =
            read_u64(&dir.join("scaling_min_freq")).map(|k| (k as f64 / 1000.0).round());
        let scaling_max_mhz =
            read_u64(&dir.join("scaling_max_freq")).map(|k| (k as f64 / 1000.0).round());

        out.push(json!({
            "key": key,
            "curPath": if cur_path.is_file() { cur_path.to_string_lossy().into_owned() } else { String::new() },
            "driver": driver,
            "governor": governor,
            "availableGovernors": avail_govs,
            "epp": epp,
            "minMhz": min_mhz,
            "maxMhz": max_mhz,
            "scalingMinMhz": scaling_min_mhz,
            "scalingMaxMhz": scaling_max_mhz,
            "curMhz": cur_mhz,
            "cpus": cpus,
        }));
    }
    out
}

fn collect_temp_sensors() -> (Vec<JsonValue>, String) {
    let mut temps = Vec::new();
    let mut cpu_temp_path = String::new();

    if let Ok(rd) = fs::read_dir("/sys/class/hwmon") {
        let mut dirs: Vec<std::path::PathBuf> = rd.flatten().map(|e| e.path()).collect();
        dirs.sort();
        for dir in dirs {
            let chip = read_str(&dir.join("name"));
            if chip.is_empty() {
                continue;
            }
            for idx in 1..=32u32 {
                let input = dir.join(format!("temp{idx}_input"));
                if !input.is_file() {
                    continue;
                }
                let raw_label = read_str(&dir.join(format!("temp{idx}_label")));
                let label = if raw_label.is_empty() {
                    format!("{chip} #{idx}")
                } else {
                    raw_label
                };
                let crit_c = read_milli_c(&dir.join(format!("temp{idx}_crit")));
                let val_c = read_milli_c(&input);
                let (is_cpu, is_cpu_sensor, sensor_kind) = classify_temp_sensor(&chip, &label);
                let path_str = input.to_string_lossy().into_owned();
                if is_cpu && cpu_temp_path.is_empty() {
                    cpu_temp_path = path_str.clone();
                }
                temps.push(json!({
                    "path": path_str,
                    "label": label,
                    "source": "hwmon",
                    "hwmonName": chip,
                    "isCpu": is_cpu,
                    "isCpuSensor": is_cpu_sensor,
                    "sensorKind": sensor_kind,
                    "critC": crit_c,
                    "value": val_c,
                }));
            }
        }
    }

    // Fallback to /sys/class/thermal/thermal_zone* if no primary CPU sensor found in hwmon
    if cpu_temp_path.is_empty() {
        if let Ok(rd) = fs::read_dir("/sys/class/thermal") {
            let mut dirs: Vec<std::path::PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.file_name()
                        .and_then(|n| n.to_str())
                        .map(|n| n.starts_with("thermal_zone"))
                        .unwrap_or(false)
                })
                .collect();
            dirs.sort();
            for dir in dirs {
                let ttype = read_str(&dir.join("type"));
                let input = dir.join("temp");
                if !input.is_file() {
                    continue;
                }
                let val_c = read_milli_c(&input);
                let (is_cpu, is_cpu_sensor, sensor_kind) = classify_temp_sensor(&ttype, &ttype);
                let path_str = input.to_string_lossy().into_owned();
                if is_cpu && cpu_temp_path.is_empty() {
                    cpu_temp_path = path_str.clone();
                }
                temps.push(json!({
                    "path": path_str,
                    "label": ttype,
                    "source": "thermal",
                    "hwmonName": ttype,
                    "isCpu": is_cpu,
                    "isCpuSensor": is_cpu_sensor,
                    "sensorKind": sensor_kind,
                    "critC": JsonValue::Null,
                    "value": val_c,
                }));
            }
        }
    }

    (temps, cpu_temp_path)
}

fn collect_blocks() -> (Vec<JsonValue>, Vec<JsonValue>) {
    let mut blocks = Vec::new();
    let mut aux_blocks = Vec::new();

    if let Ok(rd) = fs::read_dir("/sys/block") {
        let mut names: Vec<String> = rd
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();

        for name in names {
            if name.starts_with("loop") || name.starts_with("ram") || name.starts_with("sr") {
                continue;
            }
            let dir = Path::new("/sys/block").join(&name);
            let sectors = read_u64(&dir.join("size")).unwrap_or(0);
            let bytes = sectors.saturating_mul(512);
            let model = read_str(&dir.join("device/model"));

            if name.starts_with("zram") || name.starts_with("dm-") || name.starts_with("md") {
                let kind = if name.starts_with("zram") {
                    "zram"
                } else {
                    "virtual"
                };
                aux_blocks.push(json!({
                    "name": name,
                    "kind": kind,
                    "bytes": bytes,
                    "model": model,
                }));
                continue;
            }

            let rotational = read_u64(&dir.join("queue/rotational")).unwrap_or(0) == 1;
            let mut partitions = Vec::new();
            if let Ok(sub) = fs::read_dir(&dir) {
                let mut part_names: Vec<String> = sub
                    .flatten()
                    .filter(|e| e.path().join("partition").is_file())
                    .map(|e| e.file_name().to_string_lossy().into_owned())
                    .collect();
                part_names.sort();
                for pname in part_names {
                    let psec = read_u64(&dir.join(&pname).join("size")).unwrap_or(0);
                    partitions.push(json!({
                        "name": pname,
                        "bytes": psec.saturating_mul(512),
                    }));
                }
            }

            blocks.push(json!({
                "name": name,
                "model": model,
                "bytes": bytes,
                "rotational": rotational,
                "partitions": partitions,
            }));
        }
    }

    (blocks, aux_blocks)
}

fn collect_power_domains() -> (Vec<JsonValue>, Vec<JsonValue>) {
    let mut powers = Vec::new();
    let mut rapl = Vec::new();

    if let Ok(rd) = fs::read_dir("/sys/class/powercap") {
        let mut dirs: Vec<std::path::PathBuf> = rd.flatten().map(|e| e.path()).collect();
        dirs.sort();
        for dir in dirs {
            let energy = dir.join("energy_uj");
            if fs::File::open(&energy).is_ok() {
                let name = read_str(&dir.join("name"));
                let max_range = read_u64(&dir.join("max_energy_range_uj")).unwrap_or(0);
                rapl.push(json!({
                    "name": if name.is_empty() { dir.file_name().unwrap_or_default().to_string_lossy().into_owned() } else { name },
                    "path": energy.to_string_lossy().into_owned(),
                    "maxRangeUj": max_range,
                }));
            }
        }
    }

    if let Ok(rd) = fs::read_dir("/sys/class/hwmon") {
        for e in rd.flatten() {
            let dir = e.path();
            let chip = read_str(&dir.join("name"));
            for idx in 1..=8u32 {
                let p_in = dir.join(format!("power{idx}_input"));
                if let Some(uw) = read_u64(&p_in) {
                    let label = read_str(&dir.join(format!("power{idx}_label")));
                    powers.push(json!({
                        "path": p_in.to_string_lossy().into_owned(),
                        "label": if label.is_empty() { format!("{chip} power{idx}") } else { label },
                        "hwmonName": chip,
                        "value": (uw as f64 / 1_000_000.0 * 100.0).round() / 100.0,
                    }));
                }
            }
        }
    }

    (powers, rapl)
}

/// Build the hardware discovery payload directly from `/proc` and `/sys` (zero `lscpu` / shell).
pub fn collect_discovery() -> JsonValue {
    let page_size = unsafe { libc::sysconf(libc::_SC_PAGESIZE) }.max(4096) as u64;
    let clk_tck = unsafe { libc::sysconf(libc::_SC_CLK_TCK) }.max(1) as u64;
    let cpuinfo = parse_cpuinfo(&fs::read_to_string("/proc/cpuinfo").unwrap_or_default());

    let mut cpu_ids: Vec<usize> = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/devices/system/cpu") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if let Some(rest) = name.strip_prefix("cpu") {
                if !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit()) {
                    if let Ok(id) = rest.parse::<usize>() {
                        cpu_ids.push(id);
                    }
                }
            }
        }
    }
    cpu_ids.sort();
    let cpu_count = cpu_ids.len().max(cpuinfo.logical_count);

    let mut topology = Vec::new();
    let mut freq_by_cpu: serde_json::Map<String, JsonValue> = serde_json::Map::new();
    let mut max_freqs: HashMap<usize, f64> = HashMap::new();
    let mut capacities: HashMap<usize, u64> = HashMap::new();
    let mut global_max_freq = 0.0_f64;

    for &id in &cpu_ids {
        let base = Path::new("/sys/devices/system/cpu").join(format!("cpu{id}"));
        let topo = base.join("topology");
        let pkg_id = read_u64(&topo.join("physical_package_id")).unwrap_or(0);
        let core_id = read_u64(&topo.join("core_id")).unwrap_or(id as u64);
        let die_id = read_u64(&topo.join("die_id")).unwrap_or(0);
        let cluster_id = read_u64(&topo.join("cluster_id")).unwrap_or(0);
        let capacity = read_u64(&base.join("cpu_capacity"));
        if let Some(cap) = capacity {
            capacities.insert(id, cap);
        }

        let cf = base.join("cpufreq");
        let cur_mhz = read_u64(&cf.join("scaling_cur_freq")).map(|k| (k as f64 / 1000.0).round());
        let min_mhz = read_u64(&cf.join("cpuinfo_min_freq")).map(|k| (k as f64 / 1000.0).round());
        let max_mhz = read_u64(&cf.join("cpuinfo_max_freq")).map(|k| (k as f64 / 1000.0).round());
        let base_mhz = read_u64(&cf.join("base_frequency")).map(|k| (k as f64 / 1000.0).round());

        if let Some(m) = max_mhz {
            max_freqs.insert(id, m);
            if m > global_max_freq {
                global_max_freq = m;
            }
        }

        topology.push(json!({
            "cpu": id,
            "packageId": pkg_id,
            "coreId": core_id,
            "dieId": die_id,
            "clusterId": cluster_id,
            "online": true,
            "capacity": capacity,
        }));

        freq_by_cpu.insert(
            id.to_string(),
            json!({
                "curMhz": cur_mhz,
                "minMhz": min_mhz,
                "maxMhz": max_mhz,
                "baseMhz": base_mhz,
            }),
        );
    }

    // Hybrid P-core / E-core detection:
    // 1) Primary (Intel hybrid x86): /sys/devices/cpu_core/cpus + /sys/devices/cpu_atom/cpus
    let mut p_cores = parse_cpulist(&read_str(Path::new("/sys/devices/cpu_core/cpus")));
    let mut e_cores = parse_cpulist(&read_str(Path::new("/sys/devices/cpu_atom/cpus")));

    // 2) Fallback: cpuinfo_max_freq tiers or ARM cpu_capacity
    if p_cores.is_empty() && e_cores.is_empty() {
        let mut distinct_freqs: Vec<u64> = max_freqs.values().map(|f| *f as u64).collect();
        distinct_freqs.sort();
        distinct_freqs.dedup();
        if distinct_freqs.len() >= 2 && global_max_freq > 0.0 {
            let threshold = global_max_freq * 0.92;
            for &id in &cpu_ids {
                if let Some(&m) = max_freqs.get(&id) {
                    if m >= threshold {
                        p_cores.push(id);
                    } else {
                        e_cores.push(id);
                    }
                }
            }
        } else if !capacities.is_empty() {
            let max_cap = capacities.values().copied().max().unwrap_or(0);
            let min_cap = capacities.values().copied().min().unwrap_or(0);
            if max_cap > min_cap {
                for &id in &cpu_ids {
                    if let Some(&cap) = capacities.get(&id) {
                        if cap >= max_cap {
                            p_cores.push(id);
                        } else {
                            e_cores.push(id);
                        }
                    }
                }
            }
        }
    }

    // Discover CPU caches from cpu0/cache/index*
    let mut caches_map: BTreeMap<(u64, String), (u64, usize)> = BTreeMap::new();
    for &id in &cpu_ids {
        let cdir = Path::new("/sys/devices/system/cpu").join(format!("cpu{id}/cache"));
        if let Ok(rd) = fs::read_dir(cdir) {
            for e in rd.flatten() {
                let p = e.path();
                let level = match read_u64(&p.join("level")) {
                    Some(v) => v,
                    None => continue,
                };
                let ctype = read_str(&p.join("type"));
                let size_str = read_str(&p.join("size"));
                let bytes = parse_cache_size(&size_str);
                let shared = read_str(&p.join("shared_cpu_list"));
                let first_cpu = shared
                    .split([',', '-'])
                    .next()
                    .and_then(|s| s.parse::<usize>().ok())
                    .unwrap_or(id);
                if first_cpu == id && bytes > 0 {
                    let entry = caches_map.entry((level, ctype)).or_insert((bytes, 0));
                    entry.1 += 1;
                }
            }
        }
    }
    let caches: Vec<JsonValue> = caches_map
        .into_iter()
        .map(|((level, ctype), (bytes, instances))| {
            json!({
                "level": level,
                "type": ctype,
                "sizeBytes": bytes,
                "instances": instances,
            })
        })
        .collect();

    // Discover DRM GPUs
    let mut gpus = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/class/drm") {
        let mut card_names: Vec<String> = rd
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|n| n.starts_with("card") && !n.contains('-'))
            .collect();
        card_names.sort();
        for card in card_names {
            let dev = Path::new("/sys/class/drm").join(&card).join("device");
            if !dev.exists() {
                continue;
            }
            let vendor_id = read_str(&dev.join("vendor")).to_lowercase();
            let device_id = read_str(&dev.join("device")).to_lowercase();
            let vendor = match vendor_id.as_str() {
                "0x10de" => "nvidia",
                "0x1002" => "amd",
                "0x8086" => "intel",
                _ => "other",
            };
            let bus_id = fs::read_link(&dev)
                .ok()
                .and_then(|p| p.file_name().map(|s| s.to_string_lossy().into_owned()))
                .unwrap_or_default()
                .to_lowercase();
            gpus.push(json!({
                "id": card,
                "vendor": vendor,
                "vendorId": vendor_id,
                "deviceId": device_id,
                "busId": bus_id,
                "name": match vendor {
                    "nvidia" => "NVIDIA GPU",
                    "amd" => "AMD Radeon",
                    "intel" => "Intel Graphics",
                    _ => "GPU",
                },
                "gpuType": if vendor == "nvidia" { "dedicated" } else { "integrated" },
                "apis": [],
            }));
        }
    }

    let freq_policies = collect_freq_policies();
    let boost_state = collect_boost_state();
    let (temps, cpu_temp_path) = collect_temp_sensors();
    let (blocks, aux_blocks) = collect_blocks();
    let (powers, rapl_domains) = collect_power_domains();
    let cpu_freq_path = Path::new("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq");
    let arch = std::env::consts::ARCH;

    json!({
        "type": "discovery",
        "pagesize": page_size,
        "clkTck": clk_tck,
        "cpuCount": cpu_count,
        "arch": arch,
        "cpuModel": cpuinfo.model,
        "cpuVendor": cpuinfo.vendor,
        "cpuFlags": cpuinfo.flags,
        "cpuFreqPath": if cpu_freq_path.is_file() { cpu_freq_path.to_string_lossy().into_owned() } else { String::new() },
        "cpuTempPath": cpu_temp_path,
        "cpuTopology": topology,
        "cpuCaches": caches,
        "cpuFreqPolicies": freq_policies,
        "cpuFreqByCpu": freq_by_cpu,
        "cpuHybrid": { "p": p_cores, "e": e_cores },
        "cpuBoostState": boost_state,
        "temps": temps,
        "powers": powers,
        "raplDomains": rapl_domains,
        "blocks": blocks,
        "auxBlocks": aux_blocks,
        "gpus": gpus,
    })
}

fn parse_cache_size(s: &str) -> u64 {
    let trimmed = s.trim();
    if let Some(k) = trimmed.strip_suffix('K') {
        return k.trim().parse::<u64>().unwrap_or(0).saturating_mul(1024);
    }
    if let Some(m) = trimmed.strip_suffix('M') {
        return m
            .trim()
            .parse::<u64>()
            .unwrap_or(0)
            .saturating_mul(1024 * 1024);
    }
    trimmed.parse::<u64>().unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_cpuinfo_fields() {
        let sample = "\
processor\t: 0
vendor_id\t: GenuineIntel
model name\t: Intel(R) Core(TM) Ultra 7 155H
flags\t\t: fpu vme avx2 vmx

processor\t: 1
vendor_id\t: GenuineIntel
model name\t: Intel(R) Core(TM) Ultra 7 155H
flags\t\t: fpu vme avx2 vmx
";
        let info = parse_cpuinfo(sample);
        assert_eq!(info.logical_count, 2);
        assert_eq!(info.vendor, "GenuineIntel");
        assert!(info.model.contains("Ultra 7"));
        assert!(info.flags.contains("vmx"));
    }

    #[test]
    fn parses_hybrid_cpulist_ranges_and_commas() {
        assert_eq!(parse_cpulist("0-7\n"), vec![0, 1, 2, 3, 4, 5, 6, 7]);
        assert_eq!(parse_cpulist("0,2,4-7"), vec![0, 2, 4, 5, 6, 7]);
        assert_eq!(parse_cpulist("8-23"), (8..=23).collect::<Vec<_>>());
        assert!(parse_cpulist("").is_empty());
    }

    #[test]
    fn parses_intel_pstate_no_turbo() {
        assert_eq!(parse_intel_no_turbo("0\n"), Some(true));
        assert_eq!(parse_intel_no_turbo("1"), Some(false));
        assert_eq!(parse_intel_no_turbo(""), None);
    }

    #[test]
    fn classifies_coretemp_and_thermal_sensors() {
        assert_eq!(
            classify_temp_sensor("coretemp", "Package id 0"),
            (true, true, "package")
        );
        assert_eq!(
            classify_temp_sensor("coretemp", "Core 4"),
            (false, true, "core")
        );
        assert_eq!(
            classify_temp_sensor("x86_pkg_temp", "x86_pkg_temp"),
            (true, true, "package")
        );
        assert_eq!(
            classify_temp_sensor("nvme", "Composite"),
            (false, false, "other")
        );
    }
}
