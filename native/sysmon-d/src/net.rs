use serde::Serialize;
use std::collections::HashMap;
use std::ffi::CStr;
use std::fs;
use std::net::{Ipv4Addr, Ipv6Addr};
use std::path::Path;
use std::time::Instant;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NetInterfaceMetric {
    pub name: String,
    pub connection_type: String,
    pub is_active: bool,
    pub is_virtual: bool,
    pub ipv4: String,
    pub ipv6: String,
    pub mac: String,
    pub operstate: String,
    pub up: bool,
    pub speed_mbps: Option<i64>,
    pub rx_bytes: u64,
    pub tx_bytes: u64,
    pub rx_rate: f64,
    pub tx_rate: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NetFullMetrics {
    pub iface: String,
    pub ip_address: String,
    pub connection_type: String,
    pub vpn_active: bool,
    pub rx_bps: f64,
    pub tx_bps: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub interfaces: Option<Vec<NetInterfaceMetric>>,
}

/// Pure parser for `/proc/net/route`: returns default-route interface with lowest metric.
pub fn parse_proc_route(text: &str) -> String {
    let mut best = String::new();
    let mut best_metric = u64::MAX;
    for line in text.lines().skip(1) {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() < 8 {
            continue;
        }
        if parts[1] != "00000000" {
            continue;
        }
        let flags = u32::from_str_radix(parts[3], 16).unwrap_or(0);
        if (flags & 1) == 0 {
            continue;
        }
        let metric = parts[6].parse::<u64>().unwrap_or(0);
        if metric < best_metric {
            best_metric = metric;
            best = parts[0].to_string();
        }
    }
    best
}

/// Pure parser for `/proc/net/dev`: returns `iface -> (rx_bytes, tx_bytes)`.
pub fn parse_proc_net_dev(text: &str) -> HashMap<String, (u64, u64)> {
    let mut map = HashMap::new();
    for line in text.lines().skip(2) {
        let Some((name, rest)) = line.split_once(':') else {
            continue;
        };
        let iface = name.trim();
        if iface.is_empty() {
            continue;
        }
        let nums: Vec<&str> = rest.split_whitespace().collect();
        if nums.len() >= 9 {
            let rx = nums[0].parse::<u64>().unwrap_or(0);
            let tx = nums[8].parse::<u64>().unwrap_or(0);
            map.insert(iface.to_string(), (rx, tx));
        }
    }
    map
}

/// Classify a network interface into `(connection_type, is_virtual, is_vpn)`.
pub fn classify_iface(name: &str, has_wireless: bool) -> (&'static str, bool, bool) {
    let low = name.to_ascii_lowercase();
    if low.starts_with("tun")
        || low.starts_with("tap")
        || low.starts_with("wg")
        || low.starts_with("tailscale")
        || low.starts_with("ppp")
        || low.starts_with("nordlynx")
    {
        return ("vpn", true, true);
    }
    let is_virt = low == "lo"
        || low.starts_with("docker")
        || low.starts_with("veth")
        || low.starts_with("br-")
        || low.starts_with("virbr")
        || low.starts_with("cni")
        || low.starts_with("podman")
        || low.starts_with("vmnet")
        || low.starts_with("vboxnet");
    if is_virt {
        return ("other", true, false);
    }
    if has_wireless || low.starts_with("wl") {
        return ("wifi", false, false);
    }
    if low.starts_with("en") || low.starts_with("eth") {
        return ("ethernet", false, false);
    }
    ("other", false, false)
}

#[derive(Default)]
struct IfAddrInfo {
    ipv4: Option<String>,
    ipv6: Option<String>,
    up: bool,
}

/// Collect IPv4, IPv6, and IFF_UP flags for all interfaces via `libc::getifaddrs`.
fn collect_ifaddrs() -> HashMap<String, IfAddrInfo> {
    let mut map: HashMap<String, IfAddrInfo> = HashMap::new();
    let mut ifap: *mut libc::ifaddrs = std::ptr::null_mut();
    if unsafe { libc::getifaddrs(&mut ifap) } != 0 || ifap.is_null() {
        return map;
    }

    let mut cur = ifap;
    while !cur.is_null() {
        let ifa = unsafe { &*cur };
        if !ifa.ifa_name.is_null() {
            if let Ok(name) = unsafe { CStr::from_ptr(ifa.ifa_name) }.to_str() {
                let entry = map.entry(name.to_string()).or_default();
                if (ifa.ifa_flags & (libc::IFF_UP as u32)) != 0 {
                    entry.up = true;
                }
                if !ifa.ifa_addr.is_null() {
                    let family = unsafe { (*ifa.ifa_addr).sa_family as i32 };
                    if family == libc::AF_INET && entry.ipv4.is_none() {
                        let sin = unsafe { &*(ifa.ifa_addr as *const libc::sockaddr_in) };
                        let ip = Ipv4Addr::from(u32::from_be(sin.sin_addr.s_addr));
                        if !ip.is_loopback() {
                            entry.ipv4 = Some(ip.to_string());
                        }
                    } else if family == libc::AF_INET6 && entry.ipv6.is_none() {
                        let sin6 = unsafe { &*(ifa.ifa_addr as *const libc::sockaddr_in6) };
                        let ip = Ipv6Addr::from(sin6.sin6_addr.s6_addr);
                        // Prefer non-loopback, non-link-local when available
                        if !ip.is_loopback() && (ip.segments()[0] & 0xffc0) != 0xfe80 {
                            entry.ipv6 = Some(ip.to_string());
                        }
                    }
                }
            }
        }
        cur = ifa.ifa_next;
    }

    unsafe { libc::freeifaddrs(ifap) };
    map
}

fn read_sys_str(path: &Path) -> String {
    fs::read_to_string(path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

pub struct NetSampler {
    prev_dev: HashMap<String, (u64, u64)>,
    prev_at: Option<Instant>,
}

impl NetSampler {
    pub fn new() -> Self {
        Self {
            prev_dev: HashMap::new(),
            prev_at: None,
        }
    }

    pub fn collect(&mut self, include_interfaces: bool) -> NetFullMetrics {
        let now = Instant::now();
        let dt = self
            .prev_at
            .map(|t| now.duration_since(t).as_secs_f64())
            .unwrap_or(0.0);

        let dev_text = fs::read_to_string("/proc/net/dev").unwrap_or_default();
        let cur_dev = parse_proc_net_dev(&dev_text);

        let route_text = fs::read_to_string("/proc/net/route").unwrap_or_default();
        let mut active_iface = parse_proc_route(&route_text);

        let addrs = collect_ifaddrs();

        // Fallback active interface: first non-virtual UP interface with an IPv4 address
        if active_iface.is_empty() {
            let mut candidates: Vec<&String> = cur_dev
                .keys()
                .filter(|n| {
                    let has_wl = Path::new("/sys/class/net").join(n).join("wireless").exists();
                    let (_, is_virt, _) = classify_iface(n, has_wl);
                    !is_virt && addrs.get(*n).and_then(|a| a.ipv4.as_ref()).is_some()
                })
                .collect();
            candidates.sort();
            if let Some(first) = candidates.first() {
                active_iface = (*first).clone();
            }
        }

        let mut vpn_active = false;
        let mut active_rx = 0.0_f64;
        let mut active_tx = 0.0_f64;
        let mut list = Vec::new();

        for (name, &(rx_bytes, tx_bytes)) in &cur_dev {
            if name == "lo" {
                continue;
            }
            let sys_dir = Path::new("/sys/class/net").join(name);
            let has_wl = sys_dir.join("wireless").exists();
            let (conn_type, is_virt, is_vpn) = classify_iface(name, has_wl);

            let (rx_rate, tx_rate) = if dt > 0.05 {
                if let Some(&(prx, ptx)) = self.prev_dev.get(name) {
                    (
                        ((rx_bytes.saturating_sub(prx) as f64) / dt * 10.0).round() / 10.0,
                        ((tx_bytes.saturating_sub(ptx) as f64) / dt * 10.0).round() / 10.0,
                    )
                } else {
                    (0.0, 0.0)
                }
            } else {
                (0.0, 0.0)
            };

            let addr = addrs.get(name);
            let up = addr.map(|a| a.up).unwrap_or(false);
            if is_vpn && up {
                vpn_active = true;
            }

            let is_active = !active_iface.is_empty() && name == &active_iface;
            if is_active {
                active_rx = rx_rate;
                active_tx = tx_rate;
            }

            if include_interfaces {
                let mac = read_sys_str(&sys_dir.join("address"));
                let operstate = read_sys_str(&sys_dir.join("operstate"));
                let speed_mbps = read_sys_str(&sys_dir.join("speed"))
                    .parse::<i64>()
                    .ok()
                    .filter(|&v| v > 0);
                list.push(NetInterfaceMetric {
                    name: name.clone(),
                    connection_type: conn_type.to_string(),
                    is_active,
                    is_virtual: is_virt,
                    ipv4: addr.and_then(|a| a.ipv4.clone()).unwrap_or_default(),
                    ipv6: addr.and_then(|a| a.ipv6.clone()).unwrap_or_default(),
                    mac,
                    operstate,
                    up,
                    speed_mbps,
                    rx_bytes,
                    tx_bytes,
                    rx_rate,
                    tx_rate,
                });
            }
        }

        if include_interfaces {
            list.sort_by(|a, b| {
                b.is_active
                    .cmp(&a.is_active)
                    .then_with(|| a.is_virtual.cmp(&b.is_virtual))
                    .then_with(|| a.name.cmp(&b.name))
            });
        }

        let ip_address = addrs
            .get(&active_iface)
            .and_then(|a| a.ipv4.clone().or_else(|| a.ipv6.clone()))
            .unwrap_or_default();

        let active_conn = if active_iface.is_empty() {
            "disconnected"
        } else {
            let has_wl = Path::new("/sys/class/net")
                .join(&active_iface)
                .join("wireless")
                .exists();
            classify_iface(&active_iface, has_wl).0
        };

        self.prev_dev = cur_dev;
        self.prev_at = Some(now);

        NetFullMetrics {
            iface: active_iface,
            ip_address,
            connection_type: active_conn.to_string(),
            vpn_active,
            rx_bps: active_rx,
            tx_bps: active_tx,
            interfaces: if include_interfaces { Some(list) } else { None },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_route_lowest_metric_default() {
        let sample = "\
Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT
enp3s0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0
wlan0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0
docker0\t000011AC\t00000000\t0001\t0\t0\t0\t0000FFFF\t0\t0\t0
";
        assert_eq!(parse_proc_route(sample), "wlan0");
    }

    #[test]
    fn parses_proc_net_dev_counters() {
        let sample = "\
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo:   12345     100    0    0    0     0          0         0    12345     100    0    0    0     0       0          0
 wlan0: 9876543    1234    0    0    0     0          0         0  1234567     987    0    0    0     0       0          0
";
        let m = parse_proc_net_dev(sample);
        assert_eq!(m.get("wlan0"), Some(&(9876543, 1234567)));
        assert_eq!(m.get("lo"), Some(&(12345, 12345)));
    }

    #[test]
    fn classifies_wifi_ethernet_vpn_virtual_interfaces() {
        assert_eq!(classify_iface("wlan0", true), ("wifi", false, false));
        assert_eq!(classify_iface("enp4s0", false), ("ethernet", false, false));
        assert_eq!(classify_iface("wg0", false), ("vpn", true, true));
        assert_eq!(classify_iface("docker0", false), ("other", true, false));
    }
}
