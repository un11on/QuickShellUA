use serde::Serialize;
use std::collections::HashMap;
use std::ffi::{c_char, c_int, c_uint, c_ulonglong, c_void, CStr};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GpuMetric {
    pub card_id: String,
    pub vendor: String,
    pub name: String,
    pub bus_id: String,
    pub driver_version: String,
    pub runtime_status: String,
    pub sleeping: bool,
    pub suspended: bool,
    pub source: String,
    pub busy_pct: Option<f64>,
    pub mem_busy_pct: Option<f64>,
    pub temp_c: Option<f64>,
    pub vram_used_mib: Option<f64>,
    pub vram_total_mib: Option<f64>,
    pub power_watts: Option<f64>,
    pub power_limit_w: Option<f64>,
    pub freq_mhz: Option<f64>,
    pub max_freq_mhz: Option<f64>,
    pub mem_freq_mhz: Option<f64>,
    pub fan_percent: Option<f64>,
}

/// Returns true if the PCI device is currently runtime-suspended (D3cold/D3hot).
/// We MUST check this before calling NVML so we never wake a sleeping hybrid dGPU.
pub fn is_pci_status_suspended(status: &str) -> bool {
    status.trim().eq_ignore_ascii_case("suspended")
}

pub fn read_pci_runtime_status(bdf: &str) -> String {
    if bdf.is_empty() {
        return String::new();
    }
    let path = PathBuf::from("/sys/bus/pci/devices")
        .join(bdf)
        .join("power/runtime_status");
    fs::read_to_string(path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

/// Pure parser for DRM `/proc/<pid>/fdinfo/<fd>` text.
/// Returns `(pci_bdf, render_ns)` if the fd belongs to a DRM render client.
pub fn parse_drm_fdinfo(text: &str) -> Option<(String, u64)> {
    let mut pdev = String::new();
    let mut render_ns: Option<u64> = None;
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("drm-pdev:") {
            pdev = rest.trim().to_lowercase();
        } else if let Some(rest) = line.strip_prefix("drm-engine-render:") {
            if let Some(num_str) = rest.split_whitespace().next() {
                if let Ok(ns) = num_str.parse::<u64>() {
                    render_ns = Some(ns);
                }
            }
        }
    }
    if pdev.is_empty() {
        return None;
    }
    render_ns.map(|ns| (pdev, ns))
}

#[repr(C)]
struct NvmlUtilization {
    gpu: c_uint,
    memory: c_uint,
}

#[repr(C)]
struct NvmlMemory {
    total: c_ulonglong,
    free: c_ulonglong,
    used: c_ulonglong,
}

#[repr(C)]
struct NvmlPciInfo {
    bus_id_legacy: [c_char; 16],
    domain: c_uint,
    bus: c_uint,
    device: c_uint,
    pci_device_id: c_uint,
    pci_sub_system_id: c_uint,
    bus_id: [c_char; 32],
}

type FnNvmlInit = unsafe extern "C" fn() -> c_int;
type FnNvmlShutdown = unsafe extern "C" fn() -> c_int;
type FnNvmlDriverVer = unsafe extern "C" fn(*mut c_char, c_uint) -> c_int;
type FnNvmlDeviceCount = unsafe extern "C" fn(*mut c_uint) -> c_int;
type FnNvmlDeviceHandle = unsafe extern "C" fn(c_uint, *mut *mut c_void) -> c_int;
type FnNvmlDeviceName = unsafe extern "C" fn(*mut c_void, *mut c_char, c_uint) -> c_int;
type FnNvmlDevicePci = unsafe extern "C" fn(*mut c_void, *mut NvmlPciInfo) -> c_int;
type FnNvmlDeviceUtil = unsafe extern "C" fn(*mut c_void, *mut NvmlUtilization) -> c_int;
type FnNvmlDeviceTemp = unsafe extern "C" fn(*mut c_void, c_uint, *mut c_uint) -> c_int;
type FnNvmlDeviceMem = unsafe extern "C" fn(*mut c_void, *mut NvmlMemory) -> c_int;
type FnNvmlDevicePower = unsafe extern "C" fn(*mut c_void, *mut c_uint) -> c_int;
type FnNvmlDeviceClock = unsafe extern "C" fn(*mut c_void, c_uint, *mut c_uint) -> c_int;
type FnNvmlDeviceFan = unsafe extern "C" fn(*mut c_void, *mut c_uint) -> c_int;

struct NvmlLib {
    handle: *mut c_void,
    init: FnNvmlInit,
    shutdown: FnNvmlShutdown,
    driver_ver: Option<FnNvmlDriverVer>,
    device_count: FnNvmlDeviceCount,
    device_handle: FnNvmlDeviceHandle,
    device_name: Option<FnNvmlDeviceName>,
    device_pci: Option<FnNvmlDevicePci>,
    device_util: Option<FnNvmlDeviceUtil>,
    device_temp: Option<FnNvmlDeviceTemp>,
    device_mem: Option<FnNvmlDeviceMem>,
    device_power: Option<FnNvmlDevicePower>,
    device_power_limit: Option<FnNvmlDevicePower>,
    device_clock: Option<FnNvmlDeviceClock>,
    device_max_clock: Option<FnNvmlDeviceClock>,
    device_fan: Option<FnNvmlDeviceFan>,
    initialized: bool,
}

unsafe impl Send for NvmlLib {}

impl NvmlLib {
    fn try_load() -> Option<Self> {
        let lib_names = [b"libnvidia-ml.so.1\0".as_slice(), b"libnvidia-ml.so\0".as_slice()];
        let mut handle: *mut c_void = std::ptr::null_mut();
        for name in lib_names {
            handle = unsafe { libc::dlopen(name.as_ptr().cast::<c_char>(), libc::RTLD_LAZY | libc::RTLD_LOCAL) };
            if !handle.is_null() {
                break;
            }
        }
        if handle.is_null() {
            return None;
        }
        unsafe {
            let sym = |n: &[u8]| -> *mut c_void { libc::dlsym(handle, n.as_ptr().cast::<c_char>()) };
            let init_p = sym(b"nvmlInit_v2\0");
            let shutdown_p = sym(b"nvmlShutdown\0");
            let count_p = sym(b"nvmlDeviceGetCount_v2\0");
            let dev_p = sym(b"nvmlDeviceGetHandleByIndex_v2\0");
            if init_p.is_null() || shutdown_p.is_null() || count_p.is_null() || dev_p.is_null() {
                libc::dlclose(handle);
                return None;
            }
            let opt_sym = |n: &[u8]| -> Option<*mut c_void> {
                let p = sym(n);
                if p.is_null() { None } else { Some(p) }
            };
            Some(Self {
                handle,
                init: std::mem::transmute::<*mut c_void, FnNvmlInit>(init_p),
                shutdown: std::mem::transmute::<*mut c_void, FnNvmlShutdown>(shutdown_p),
                driver_ver: opt_sym(b"nvmlSystemGetDriverVersion\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDriverVer>(p)),
                device_count: std::mem::transmute::<*mut c_void, FnNvmlDeviceCount>(count_p),
                device_handle: std::mem::transmute::<*mut c_void, FnNvmlDeviceHandle>(dev_p),
                device_name: opt_sym(b"nvmlDeviceGetName\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceName>(p)),
                device_pci: opt_sym(b"nvmlDeviceGetPciInfo_v3\0")
                    .or_else(|| opt_sym(b"nvmlDeviceGetPciInfo_v2\0"))
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDevicePci>(p)),
                device_util: opt_sym(b"nvmlDeviceGetUtilizationRates\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceUtil>(p)),
                device_temp: opt_sym(b"nvmlDeviceGetTemperature\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceTemp>(p)),
                device_mem: opt_sym(b"nvmlDeviceGetMemoryInfo\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceMem>(p)),
                device_power: opt_sym(b"nvmlDeviceGetPowerUsage\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDevicePower>(p)),
                device_power_limit: opt_sym(b"nvmlDeviceGetPowerManagementLimit\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDevicePower>(p)),
                device_clock: opt_sym(b"nvmlDeviceGetClockInfo\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceClock>(p)),
                device_max_clock: opt_sym(b"nvmlDeviceGetMaxClockInfo\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceClock>(p)),
                device_fan: opt_sym(b"nvmlDeviceGetFanSpeed\0")
                    .map(|p| std::mem::transmute::<*mut c_void, FnNvmlDeviceFan>(p)),
                initialized: false,
            })
        }
    }

    fn ensure_init(&mut self) -> bool {
        if self.initialized {
            return true;
        }
        let rc = unsafe { (self.init)() };
        if rc == 0 {
            self.initialized = true;
            true
        } else {
            false
        }
    }

    fn query_active_devices(&mut self) -> HashMap<String, NvmlSample> {
        let mut map = HashMap::new();
        if !self.ensure_init() {
            return map;
        }
        let driver = if let Some(f) = self.driver_ver {
            let mut buf = [0 as c_char; 80];
            if unsafe { f(buf.as_mut_ptr(), 80) } == 0 {
                unsafe { CStr::from_ptr(buf.as_ptr()) }.to_string_lossy().into_owned()
            } else {
                String::new()
            }
        } else {
            String::new()
        };

        let mut count: c_uint = 0;
        if unsafe { (self.device_count)(&mut count) } != 0 {
            return map;
        }
        for idx in 0..count {
            let mut dev: *mut c_void = std::ptr::null_mut();
            if unsafe { (self.device_handle)(idx, &mut dev) } != 0 || dev.is_null() {
                continue;
            }
            let bus_id = if let Some(f) = self.device_pci {
                let mut pci = NvmlPciInfo {
                    bus_id_legacy: [0; 16],
                    domain: 0,
                    bus: 0,
                    device: 0,
                    pci_device_id: 0,
                    pci_sub_system_id: 0,
                    bus_id: [0; 32],
                };
                if unsafe { f(dev, &mut pci) } == 0 {
                    format!("{:04x}:{:02x}:{:02x}.0", pci.domain, pci.bus, pci.device)
                } else {
                    String::new()
                }
            } else {
                String::new()
            };

            // Double-check runtime_status for this specific BDF before querying live metrics
            if !bus_id.is_empty() && is_pci_status_suspended(&read_pci_runtime_status(&bus_id)) {
                continue;
            }

            let name = if let Some(f) = self.device_name {
                let mut buf = [0 as c_char; 96];
                if unsafe { f(dev, buf.as_mut_ptr(), 96) } == 0 {
                    unsafe { CStr::from_ptr(buf.as_ptr()) }.to_string_lossy().into_owned()
                } else {
                    "NVIDIA GPU".to_string()
                }
            } else {
                "NVIDIA GPU".to_string()
            };

            let (busy_pct, mem_busy_pct) = if let Some(f) = self.device_util {
                let mut u = NvmlUtilization { gpu: 0, memory: 0 };
                if unsafe { f(dev, &mut u) } == 0 {
                    (Some(u.gpu as f64), Some(u.memory as f64))
                } else {
                    (None, None)
                }
            } else {
                (None, None)
            };

            let temp_c = self.device_temp.and_then(|f| {
                let mut t: c_uint = 0;
                (unsafe { f(dev, 0, &mut t) } == 0).then_some(t as f64)
            });

            let (vram_used_mib, vram_total_mib) = if let Some(f) = self.device_mem {
                let mut m = NvmlMemory { total: 0, free: 0, used: 0 };
                if unsafe { f(dev, &mut m) } == 0 {
                    (
                        Some((m.used as f64 / 1_048_576.0 * 10.0).round() / 10.0),
                        Some((m.total as f64 / 1_048_576.0 * 10.0).round() / 10.0),
                    )
                } else {
                    (None, None)
                }
            } else {
                (None, None)
            };

            let power_watts = self.device_power.and_then(|f| {
                let mut mw: c_uint = 0;
                (unsafe { f(dev, &mut mw) } == 0).then_some((mw as f64 / 1000.0 * 10.0).round() / 10.0)
            });
            let power_limit_w = self.device_power_limit.and_then(|f| {
                let mut mw: c_uint = 0;
                (unsafe { f(dev, &mut mw) } == 0).then_some((mw as f64 / 1000.0 * 10.0).round() / 10.0)
            });
            let freq_mhz = self.device_clock.and_then(|f| {
                let mut c: c_uint = 0;
                (unsafe { f(dev, 0, &mut c) } == 0).then_some(c as f64)
            });
            let mem_freq_mhz = self.device_clock.and_then(|f| {
                let mut c: c_uint = 0;
                (unsafe { f(dev, 2, &mut c) } == 0).then_some(c as f64)
            });
            let max_freq_mhz = self.device_max_clock.and_then(|f| {
                let mut c: c_uint = 0;
                (unsafe { f(dev, 0, &mut c) } == 0).then_some(c as f64)
            });
            let fan_percent = self.device_fan.and_then(|f| {
                let mut fan: c_uint = 0;
                (unsafe { f(dev, &mut fan) } == 0).then_some(fan as f64)
            });

            let key = if !bus_id.is_empty() {
                bus_id.to_lowercase()
            } else {
                format!("nv-{idx}")
            };
            map.insert(
                key,
                NvmlSample {
                    name,
                    driver_version: driver.clone(),
                    busy_pct,
                    mem_busy_pct,
                    temp_c,
                    vram_used_mib,
                    vram_total_mib,
                    power_watts,
                    power_limit_w,
                    freq_mhz,
                    max_freq_mhz,
                    mem_freq_mhz,
                    fan_percent,
                },
            );
        }
        map
    }
}

impl Drop for NvmlLib {
    fn drop(&mut self) {
        if self.initialized {
            unsafe {
                let _ = (self.shutdown)();
            }
        }
        if !self.handle.is_null() {
            unsafe {
                libc::dlclose(self.handle);
            }
        }
    }
}

struct NvmlSample {
    name: String,
    driver_version: String,
    busy_pct: Option<f64>,
    mem_busy_pct: Option<f64>,
    temp_c: Option<f64>,
    vram_used_mib: Option<f64>,
    vram_total_mib: Option<f64>,
    power_watts: Option<f64>,
    power_limit_w: Option<f64>,
    freq_mhz: Option<f64>,
    max_freq_mhz: Option<f64>,
    mem_freq_mhz: Option<f64>,
    fan_percent: Option<f64>,
}

pub struct GpuSampler {
    nvml_tried: bool,
    nvml: Option<NvmlLib>,
    prev_fdinfo_ns: HashMap<String, u64>,
    prev_fdinfo_at: Option<Instant>,
}

impl GpuSampler {
    pub fn new() -> Self {
        Self {
            nvml_tried: false,
            nvml: None,
            prev_fdinfo_ns: HashMap::new(),
            prev_fdinfo_at: None,
        }
    }

    fn sample_fdinfo_busy(&mut self, target_bdfs: &[String]) -> HashMap<String, f64> {
        let mut out = HashMap::new();
        if target_bdfs.is_empty() {
            return out;
        }
        let mut cur_totals: HashMap<String, u64> = HashMap::new();
        if let Ok(rd) = fs::read_dir("/proc") {
            for entry in rd.flatten() {
                let name = entry.file_name();
                let Some(s) = name.to_str() else { continue };
                if !s.bytes().all(|b| b.is_ascii_digit()) {
                    continue;
                }
                let fdinfo_dir = entry.path().join("fdinfo");
                let Ok(fds) = fs::read_dir(&fdinfo_dir) else { continue };
                let mut seen_for_pid: HashMap<String, u64> = HashMap::new();
                for fd in fds.flatten() {
                    let Ok(txt) = fs::read_to_string(fd.path()) else { continue };
                    if let Some((pdev, ns)) = parse_drm_fdinfo(&txt) {
                        if target_bdfs.iter().any(|b| b == &pdev) {
                            let e = seen_for_pid.entry(pdev).or_insert(0);
                            if ns > *e {
                                *e = ns;
                            }
                        }
                    }
                }
                for (bdf, ns) in seen_for_pid {
                    *cur_totals.entry(bdf).or_insert(0) += ns;
                }
            }
        }

        let now = Instant::now();
        if let Some(prev_at) = self.prev_fdinfo_at {
            let dt_ns = now.duration_since(prev_at).as_nanos() as f64;
            if dt_ns > 1_000_000.0 {
                for (bdf, &cur_ns) in &cur_totals {
                    if let Some(&prev_ns) = self.prev_fdinfo_ns.get(bdf) {
                        if cur_ns >= prev_ns {
                            let pct = ((cur_ns - prev_ns) as f64 / dt_ns * 100.0).clamp(0.0, 100.0);
                            out.insert(bdf.clone(), (pct * 10.0).round() / 10.0);
                        }
                    }
                }
            }
        }
        self.prev_fdinfo_ns = cur_totals;
        self.prev_fdinfo_at = Some(now);
        out
    }

    pub fn collect(&mut self) -> Vec<GpuMetric> {
        let mut cards = Vec::new();
        let Ok(entries) = fs::read_dir("/sys/class/drm") else {
            return cards;
        };

        struct CardScan {
            card_id: String,
            vendor: String,
            bus_id: String,
            runtime_status: String,
            suspended: bool,
            dev_dir: PathBuf,
        }

        let mut scanned: Vec<CardScan> = Vec::new();
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if !name.starts_with("card") || name.contains('-') {
                continue;
            }
            let dev_dir = entry.path().join("device");
            if !dev_dir.exists() {
                continue;
            }
            let vendor_hex = fs::read_to_string(dev_dir.join("vendor"))
                .unwrap_or_default()
                .trim()
                .to_lowercase();
            let vendor = match vendor_hex.as_str() {
                "0x10de" => "nvidia",
                "0x1002" => "amd",
                "0x8086" => "intel",
                _ => "other",
            }
            .to_string();
            let bus_id = fs::read_link(&dev_dir)
                .ok()
                .and_then(|p| p.file_name().map(|s| s.to_string_lossy().into_owned()))
                .unwrap_or_default()
                .to_lowercase();
            let runtime_status = fs::read_to_string(dev_dir.join("power/runtime_status"))
                .unwrap_or_default()
                .trim()
                .to_string();
            let suspended = is_pci_status_suspended(&runtime_status);
            scanned.push(CardScan {
                card_id: name,
                vendor,
                bus_id,
                runtime_status,
                suspended,
                dev_dir,
            });
        }
        scanned.sort_by(|a, b| a.card_id.cmp(&b.card_id));

        // Only query NVML if at least one NVIDIA GPU is NOT suspended (D3cold protection!).
        let has_awake_nvidia = scanned.iter().any(|c| c.vendor == "nvidia" && !c.suspended);
        let nvml_map = if has_awake_nvidia {
            if !self.nvml_tried {
                self.nvml_tried = true;
                self.nvml = NvmlLib::try_load();
            }
            self.nvml
                .as_mut()
                .map(|n| n.query_active_devices())
                .unwrap_or_default()
        } else {
            HashMap::new()
        };

        // Collect DRM fdinfo busy% only for awake Intel cards without gpu_busy_percent
        let intel_fdinfo_bdfs: Vec<String> = scanned
            .iter()
            .filter(|c| {
                c.vendor == "intel"
                    && !c.suspended
                    && !c.dev_dir.join("gpu_busy_percent").exists()
                    && !c.bus_id.is_empty()
            })
            .map(|c| c.bus_id.clone())
            .collect();
        let fdinfo_busy = self.sample_fdinfo_busy(&intel_fdinfo_bdfs);

        for c in scanned {
            if c.suspended {
                cards.push(GpuMetric {
                    card_id: c.card_id,
                    vendor: c.vendor.clone(),
                    name: if c.vendor == "nvidia" { "NVIDIA GPU" } else { "GPU" }.to_string(),
                    bus_id: c.bus_id,
                    driver_version: String::new(),
                    runtime_status: c.runtime_status,
                    sleeping: true,
                    suspended: true,
                    source: "pci-pm".to_string(),
                    busy_pct: Some(0.0),
                    mem_busy_pct: None,
                    temp_c: None,
                    vram_used_mib: None,
                    vram_total_mib: None,
                    power_watts: None,
                    power_limit_w: None,
                    freq_mhz: None,
                    max_freq_mhz: None,
                    mem_freq_mhz: None,
                    fan_percent: None,
                });
                continue;
            }

            if c.vendor == "nvidia" {
                if let Some(nv) = nvml_map.get(&c.bus_id).or_else(|| nvml_map.values().next()) {
                    cards.push(GpuMetric {
                        card_id: c.card_id,
                        vendor: c.vendor,
                        name: nv.name.clone(),
                        bus_id: c.bus_id,
                        driver_version: nv.driver_version.clone(),
                        runtime_status: c.runtime_status,
                        sleeping: false,
                        suspended: false,
                        source: "nvml".to_string(),
                        busy_pct: nv.busy_pct,
                        mem_busy_pct: nv.mem_busy_pct,
                        temp_c: nv.temp_c,
                        vram_used_mib: nv.vram_used_mib,
                        vram_total_mib: nv.vram_total_mib,
                        power_watts: nv.power_watts,
                        power_limit_w: nv.power_limit_w,
                        freq_mhz: nv.freq_mhz,
                        max_freq_mhz: nv.max_freq_mhz,
                        mem_freq_mhz: nv.mem_freq_mhz,
                        fan_percent: nv.fan_percent,
                    });
                    continue;
                }
            }

            // AMD / Intel sysfs + DRM fdinfo
            let busy_sysfs = fs::read_to_string(c.dev_dir.join("gpu_busy_percent"))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok());
            let busy_pct = busy_sysfs.or_else(|| fdinfo_busy.get(&c.bus_id).copied());
            let vram_used_mib = fs::read_to_string(c.dev_dir.join("mem_info_vram_used"))
                .ok()
                .and_then(|s| s.trim().parse::<u64>().ok())
                .map(|b| (b as f64 / 1_048_576.0 * 10.0).round() / 10.0);
            let vram_total_mib = fs::read_to_string(c.dev_dir.join("mem_info_vram_total"))
                .ok()
                .and_then(|s| s.trim().parse::<u64>().ok())
                .map(|b| (b as f64 / 1_048_576.0 * 10.0).round() / 10.0);

            let card_dir = PathBuf::from("/sys/class/drm").join(&c.card_id);
            let freq_mhz = fs::read_to_string(card_dir.join("gt_cur_freq_mhz"))
                .or_else(|_| fs::read_to_string(card_dir.join("gt/gt0/rps_cur_freq_mhz")))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok());
            let max_freq_mhz = fs::read_to_string(card_dir.join("gt_max_freq_mhz"))
                .or_else(|_| fs::read_to_string(card_dir.join("gt/gt0/rps_max_freq_mhz")))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok());

            let (temp_c, power_watts) = read_gpu_hwmon(&c.dev_dir);

            cards.push(GpuMetric {
                card_id: c.card_id,
                vendor: c.vendor.clone(),
                name: match c.vendor.as_str() {
                    "intel" => "Intel Graphics",
                    "amd" => "AMD Radeon",
                    _ => "GPU",
                }
                .to_string(),
                bus_id: c.bus_id,
                driver_version: String::new(),
                runtime_status: c.runtime_status,
                sleeping: false,
                suspended: false,
                source: if busy_sysfs.is_some() {
                    "sysfs"
                } else if busy_pct.is_some() {
                    "drm-fdinfo"
                } else {
                    "sysfs"
                }
                .to_string(),
                busy_pct,
                mem_busy_pct: None,
                temp_c,
                vram_used_mib,
                vram_total_mib,
                power_watts,
                power_limit_w: None,
                freq_mhz,
                max_freq_mhz,
                mem_freq_mhz: None,
                fan_percent: None,
            });
        }
        cards
    }
}

fn read_gpu_hwmon(dev_dir: &Path) -> (Option<f64>, Option<f64>) {
    let mut temp_c = None;
    let mut power_w = None;
    let Ok(hms) = fs::read_dir(dev_dir.join("hwmon")) else {
        return (None, None);
    };
    for hm in hms.flatten() {
        let p = hm.path();
        if temp_c.is_none() {
            if let Ok(raw) = fs::read_to_string(p.join("temp1_input")) {
                if let Ok(mv) = raw.trim().parse::<f64>() {
                    let c = if mv > 200.0 { mv / 1000.0 } else { mv };
                    if (0.0..=140.0).contains(&c) {
                        temp_c = Some((c * 10.0).round() / 10.0);
                    }
                }
            }
        }
        if power_w.is_none() {
            if let Ok(raw) = fs::read_to_string(p.join("power1_average"))
                .or_else(|_| fs::read_to_string(p.join("power1_input")))
            {
                if let Ok(uw) = raw.trim().parse::<f64>() {
                    power_w = Some((uw / 1_000_000.0 * 10.0).round() / 10.0);
                }
            }
        }
    }
    (temp_c, power_w)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dgpu_sleep_protection_detects_suspended() {
        assert!(is_pci_status_suspended("suspended"));
        assert!(is_pci_status_suspended("  suspended\n"));
        assert!(!is_pci_status_suspended("active"));
        assert!(!is_pci_status_suspended(""));
    }

    #[test]
    fn parses_drm_fdinfo_render_engine() {
        let sample = "\
pos:\t0
flags:\t02100002
drm-driver:\ti915
drm-pdev:\t0000:00:02.0
drm-engine-render:\t123456789 ns
";
        let parsed = parse_drm_fdinfo(sample);
        assert_eq!(parsed, Some(("0000:00:02.0".to_string(), 123_456_789)));
        assert_eq!(parse_drm_fdinfo("pos:\t0\nflags:\t0\n"), None);
    }
}
