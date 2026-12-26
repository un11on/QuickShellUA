//! Memory & performance telemetry collector for `qsua doctor --perf` and
//! `memory.status` daemon RPC. Reads directly from `/proc` and `/sys/fs/cgroup`
//! with zero external process spawns.

use serde::Serialize;
use serde_json::{json, Value as JsonValue};
use std::fs;
use std::path::Path;

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ThreadInfo {
    pub tid: u32,
    pub name: String,
    pub state: String,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct ProcStatusMem {
    pub vm_rss_kib: u64,
    pub rss_anon_kib: u64,
    pub rss_file_kib: u64,
    pub threads: u64,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct V4SmapsMem {
    pub jsgc_regions: usize,
    pub jsgc_pss_kib: u64,
    pub jit_regions: usize,
    pub jit_pss_kib: u64,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct CgroupMemStat {
    pub anon_bytes: u64,
    pub shmem_bytes: u64,
}

pub fn parse_proc_status(raw: &str) -> ProcStatusMem {
    let mut out = ProcStatusMem::default();
    for line in raw.lines() {
        let mut parts = line.split_whitespace();
        let Some(key) = parts.next() else { continue };
        let Some(val_str) = parts.next() else { continue };
        let Ok(val) = val_str.parse::<u64>() else { continue };
        match key {
            "VmRSS:" => out.vm_rss_kib = val,
            "RssAnon:" => out.rss_anon_kib = val,
            "RssFile:" => out.rss_file_kib = val,
            "Threads:" => out.threads = val,
            _ => {}
        }
    }
    out
}

pub fn parse_smaps_rollup_pss(raw: &str) -> u64 {
    for line in raw.lines() {
        if let Some(rest) = line.strip_prefix("Pss:") {
            if let Some(val) = rest.split_whitespace().next().and_then(|s| s.parse::<u64>().ok()) {
                return val;
            }
        }
    }
    0
}

pub fn parse_smaps_v4(raw: &str) -> V4SmapsMem {
    let mut out = V4SmapsMem::default();
    let mut cur_kind: u8 = 0; // 0 = none, 1 = jsgc, 2 = jit
    for line in raw.lines() {
        let first = line.as_bytes().first().copied().unwrap_or(0);
        if !first.is_ascii_uppercase() && line.contains('-') {
            if line.contains("JSGCHeap") {
                cur_kind = 1;
                out.jsgc_regions += 1;
            } else if line.contains("JITCode") || line.contains("JSVMStack") {
                cur_kind = 2;
                out.jit_regions += 1;
            } else {
                cur_kind = 0;
            }
        } else if cur_kind != 0 {
            if let Some(rest) = line.strip_prefix("Pss:") {
                if let Some(kb) = rest.split_whitespace().next().and_then(|s| s.parse::<u64>().ok()) {
                    if cur_kind == 1 {
                        out.jsgc_pss_kib += kb;
                    } else if cur_kind == 2 {
                        out.jit_pss_kib += kb;
                    }
                }
            }
        }
    }
    out
}

pub fn parse_cgroup_memory_stat(raw: &str) -> CgroupMemStat {
    let mut out = CgroupMemStat::default();
    for line in raw.lines() {
        let mut parts = line.split_whitespace();
        let Some(key) = parts.next() else { continue };
        let Some(val) = parts.next().and_then(|s| s.parse::<u64>().ok()) else { continue };
        match key {
            "anon" => out.anon_bytes = val,
            "shmem" => out.shmem_bytes = val,
            _ => {}
        }
    }
    out
}

pub fn find_pid_by_comm(target: &str) -> Option<u32> {
    let rd = fs::read_dir("/proc").ok()?;
    for entry in rd.flatten() {
        let name = entry.file_name();
        let Some(s) = name.to_str() else { continue };
        if !s.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        if let Ok(comm) = fs::read_to_string(entry.path().join("comm")) {
            if comm.trim() == target {
                if let Ok(pid) = s.parse::<u32>() {
                    return Some(pid);
                }
            }
        }
    }
    None
}

fn read_top_threads(pid: u32, max_threads: usize) -> Vec<ThreadInfo> {
    let task_dir = format!("/proc/{pid}/task");
    let Ok(rd) = fs::read_dir(&task_dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in rd.flatten() {
        let name = entry.file_name();
        let Some(tid_str) = name.to_str() else { continue };
        let Ok(tid) = tid_str.parse::<u32>() else { continue };
        let Ok(stat) = fs::read_to_string(entry.path().join("stat")) else { continue };
        let (Some(lp), Some(rp)) = (stat.find('('), stat.rfind(')')) else { continue };
        if rp <= lp {
            continue;
        }
        let tname = stat[lp + 1..rp].to_string();
        let state = stat[rp + 1..]
            .split_whitespace()
            .next()
            .unwrap_or("?")
            .to_string();
        out.push(ThreadInfo { tid, name: tname, state });
    }
    out.sort_by_key(|t| t.tid);
    out.truncate(max_threads);
    out
}

fn round2(v: f64) -> f64 {
    (v * 100.0).round() / 100.0
}

pub fn collect_perf_snapshot(explicit_qs_pid: Option<u32>, threshold_mib: u64) -> JsonValue {
    let qs_pid = explicit_qs_pid.or_else(|| find_pid_by_comm("quickshell"));
    let qsua_pid = find_pid_by_comm("qsua").unwrap_or_else(std::process::id);

    let qsua_status = fs::read_to_string(format!("/proc/{qsua_pid}/status"))
        .map(|s| parse_proc_status(&s))
        .unwrap_or_default();
    let qsua_pss_kib = fs::read_to_string(format!("/proc/{qsua_pid}/smaps_rollup"))
        .map(|s| parse_smaps_rollup_pss(&s))
        .unwrap_or(0);

    let Some(pid) = qs_pid else {
        return json!({
            "running": false,
            "quickshellPid": null,
            "qsuaPid": qsua_pid,
            "qsuaRssKiB": qsua_status.vm_rss_kib,
            "qsuaPssKiB": qsua_pss_kib,
            "pressure": "ok"
        });
    };

    let st = fs::read_to_string(format!("/proc/{pid}/status"))
        .map(|s| parse_proc_status(&s))
        .unwrap_or_default();
    let pss_kib = fs::read_to_string(format!("/proc/{pid}/smaps_rollup"))
        .map(|s| parse_smaps_rollup_pss(&s))
        .unwrap_or(0);
    let v4 = fs::read_to_string(format!("/proc/{pid}/smaps"))
        .map(|s| parse_smaps_v4(&s))
        .unwrap_or_default();

    let mut cg_cur_mib = 0.0_f64;
    let mut cg_peak_mib = 0.0_f64;
    let mut cg_shmem_mib = 0.0_f64;
    let mut cg_anon_mib = 0.0_f64;

    if let Ok(cg_raw) = fs::read_to_string(format!("/proc/{pid}/cgroup")) {
        if let Some(rel) = cg_raw.trim().rsplit(':').next() {
            let cg_path = format!("/sys/fs/cgroup{rel}");
            let base = Path::new(&cg_path);
            if let Ok(cur) = fs::read_to_string(base.join("memory.current")) {
                if let Ok(b) = cur.trim().parse::<u64>() {
                    cg_cur_mib = round2(b as f64 / 1_048_576.0);
                }
            }
            if let Ok(pk) = fs::read_to_string(base.join("memory.peak")) {
                if let Ok(b) = pk.trim().parse::<u64>() {
                    cg_peak_mib = round2(b as f64 / 1_048_576.0);
                }
            }
            if let Ok(ms) = fs::read_to_string(base.join("memory.stat")) {
                let parsed = parse_cgroup_memory_stat(&ms);
                cg_shmem_mib = round2(parsed.shmem_bytes as f64 / 1_048_576.0);
                cg_anon_mib = round2(parsed.anon_bytes as f64 / 1_048_576.0);
            }
        }
    }

    let rss_mib = st.vm_rss_kib as f64 / 1024.0;
    let thresh = threshold_mib.max(200) as f64;
    let pressure = if rss_mib >= thresh {
        "high"
    } else if rss_mib >= thresh * 0.80 {
        "elevated"
    } else {
        "ok"
    };

    let top_threads = read_top_threads(pid, 12);

    json!({
        "running": true,
        "quickshellPid": pid,
        "vmRssKiB": st.vm_rss_kib,
        "pssKiB": pss_kib,
        "rssAnonKiB": st.rss_anon_kib,
        "rssFileKiB": st.rss_file_kib,
        "threads": st.threads,
        "jsgcRegions": v4.jsgc_regions,
        "jsgcPssKiB": v4.jsgc_pss_kib,
        "jitRegions": v4.jit_regions,
        "jitPssKiB": v4.jit_pss_kib,
        "cgroupCurrentMiB": cg_cur_mib,
        "cgroupPeakMiB": cg_peak_mib,
        "cgroupShmemMiB": cg_shmem_mib,
        "cgroupAnonMiB": cg_anon_mib,
        "qsuaPid": qsua_pid,
        "qsuaRssKiB": qsua_status.vm_rss_kib,
        "qsuaPssKiB": qsua_pss_kib,
        "topThreads": top_threads,
        "pressure": pressure,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_status_and_smaps_v4_fixtures() {
        let status_fixture = "\
Name:\tquickshell
VmRSS:\t  245760 kB
RssAnon:\t  112640 kB
RssFile:\t  133120 kB
Threads:\t29
";
        let st = parse_proc_status(status_fixture);
        assert_eq!(st.vm_rss_kib, 245760);
        assert_eq!(st.rss_anon_kib, 112640);
        assert_eq!(st.rss_file_kib, 133120);
        assert_eq!(st.threads, 29);

        let smaps_fixture = "\
7f000000-7f010000 rw-s 00000000 00:01 123 /memfd:JSGCHeap:QtQml (deleted)
Size:                64 kB
Pss:                 48 kB
7f020000-7f030000 r-xs 00000000 00:01 124 /memfd:JITCode:QtQml (deleted)
Size:                16 kB
Pss:                 12 kB
7f040000-7f050000 rw-s 00000000 00:01 125 /memfd:JSVMStack:QtQml (deleted)
Size:                32 kB
Pss:                 20 kB
7f060000-7f070000 r--p 00000000 08:01 999 /usr/lib/libQt6Core.so
Pss:                500 kB
";
        let v4 = parse_smaps_v4(smaps_fixture);
        assert_eq!(v4.jsgc_regions, 1);
        assert_eq!(v4.jsgc_pss_kib, 48);
        assert_eq!(v4.jit_regions, 2);
        assert_eq!(v4.jit_pss_kib, 32);
    }

    #[test]
    fn parses_cgroup_memory_stat_fixture() {
        let stat_fixture = "\
anon 183500800
file 270000000
shmem 134217728
slab 123456
";
        let ms = parse_cgroup_memory_stat(stat_fixture);
        assert_eq!(ms.anon_bytes, 183_500_800);
        assert_eq!(ms.shmem_bytes, 134_217_728);
    }
}
