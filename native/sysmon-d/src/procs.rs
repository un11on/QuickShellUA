use serde::Serialize;
use std::collections::HashMap;
use std::fs;
use std::time::Instant;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProcessMetric {
    pub pid: u32,
    pub name: String,
    pub state: String,
    pub cpu: f64,
    pub rss_bytes: u64,
    pub ram_pct: f64,
    pub mem_pct: f64,
}

/// Pure helper computing `(rss_bytes, ram_pct)` from resident pages, page size, and total RAM.
pub fn compute_rss_metrics(rss_pages: u64, page_size: u64, mem_total_bytes: u64) -> (u64, f64) {
    let rss_bytes = rss_pages.saturating_mul(page_size);
    let ram_pct = if mem_total_bytes > 0 {
        ((rss_bytes as f64 / mem_total_bytes as f64) * 1000.0).round() / 10.0
    } else {
        0.0
    };
    (rss_bytes, ram_pct)
}

#[derive(Debug, Clone)]
pub struct RawProcStat {
    pub pid: u32,
    pub name: String,
    pub state: String,
    pub ticks: u64,
    pub rss_pages: u64,
}

/// Pure parser for a single `/proc/<pid>/stat` line (handles spaces/parens in comm).
pub fn parse_proc_stat_line(line: &str) -> Option<RawProcStat> {
    let trimmed = line.trim();
    let open = trimmed.find('(')?;
    let close = trimmed.rfind(')')?;
    if close <= open {
        return None;
    }
    let pid: u32 = trimmed[..open].trim().parse().ok()?;
    let name = trimmed[open + 1..close].to_string();
    let rest = trimmed.get(close + 1..)?.trim();
    let parts: Vec<&str> = rest.split_whitespace().collect();
    // In /proc/<pid>/stat after "(comm) ":
    // parts[0] = state (field 3)
    // parts[11] = utime (field 14)
    // parts[12] = stime (field 15)
    // parts[21] = rss in pages (field 24)
    if parts.len() < 22 {
        return None;
    }
    let state = parts[0].to_string();
    let utime: u64 = parts[11].parse().ok()?;
    let stime: u64 = parts[12].parse().ok()?;
    let rss_pages: u64 = parts[21].parse().unwrap_or(0);
    Some(RawProcStat {
        pid,
        name,
        state,
        ticks: utime.saturating_add(stime),
        rss_pages,
    })
}

pub struct ProcessSampler {
    prev_ticks: HashMap<u32, u64>,
    prev_at: Option<Instant>,
    page_size: u64,
    clk_tck: f64,
}

impl ProcessSampler {
    pub fn new() -> Self {
        let page_size = unsafe { libc::sysconf(libc::_SC_PAGESIZE) }.max(4096) as u64;
        let clk_tck = unsafe { libc::sysconf(libc::_SC_CLK_TCK) }.max(1) as f64;
        Self {
            prev_ticks: HashMap::new(),
            prev_at: None,
            page_size,
            clk_tck,
        }
    }

    pub fn collect(&mut self, mem_total_bytes: u64, limit: usize) -> Vec<ProcessMetric> {
        let now = Instant::now();
        let dt = self
            .prev_at
            .map(|t| now.duration_since(t).as_secs_f64())
            .unwrap_or(0.0);

        let mut next_ticks = HashMap::new();
        let mut list = Vec::new();

        if let Ok(rd) = fs::read_dir("/proc") {
            for entry in rd.flatten() {
                let fname = entry.file_name();
                let Some(s) = fname.to_str() else { continue };
                if !s.bytes().all(|b| b.is_ascii_digit()) {
                    continue;
                }
                let Ok(raw) = fs::read_to_string(entry.path().join("stat")) else {
                    continue;
                };
                let Some(st) = parse_proc_stat_line(&raw) else {
                    continue;
                };
                let cpu = if dt > 0.05 {
                    if let Some(&prev) = self.prev_ticks.get(&st.pid) {
                        if st.ticks >= prev {
                            let pct = ((st.ticks - prev) as f64 / (dt * self.clk_tck)) * 100.0;
                            (pct * 10.0).round() / 10.0
                        } else {
                            0.0
                        }
                    } else {
                        0.0
                    }
                } else {
                    0.0
                };
                next_ticks.insert(st.pid, st.ticks);
                let (rss_bytes, ram_pct) =
                    compute_rss_metrics(st.rss_pages, self.page_size, mem_total_bytes);
                list.push(ProcessMetric {
                    pid: st.pid,
                    name: st.name,
                    state: st.state,
                    cpu,
                    rss_bytes,
                    ram_pct,
                    mem_pct: ram_pct,
                });
            }
        }

        self.prev_ticks = next_ticks;
        self.prev_at = Some(now);

        list.sort_by(|a, b| {
            b.cpu
                .partial_cmp(&a.cpu)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| b.rss_bytes.cmp(&a.rss_bytes))
                .then_with(|| a.pid.cmp(&b.pid))
        });
        list.truncate(limit);
        list
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_stat_with_parens_in_comm() {
        let line = "4242 (Web Content (1)) S 1000 4242 4242 0 -1 4194304 100 0 0 0 150 50 0 0 20 0 8 0 12345 100000 4096 18446744073709551615 0 0 0 0 0 0 0 0 0 0 0 0 17 1 0 0 0 0 0";
        let st = parse_proc_stat_line(line).expect("valid stat");
        assert_eq!(st.pid, 4242);
        assert_eq!(st.name, "Web Content (1)");
        assert_eq!(st.state, "S");
        assert_eq!(st.ticks, 200);
        assert_eq!(st.rss_pages, 4096);
    }

    #[test]
    fn computes_rss_bytes_and_ram_pct() {
        let (rss, pct) = compute_rss_metrics(65536, 4096, 16 * 1024 * 1024 * 1024);
        assert_eq!(rss, 268_435_456); // 256 MiB
        assert!((pct - 1.6).abs() < 0.05);
    }
}
