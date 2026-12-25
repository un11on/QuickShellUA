use serde::Serialize;
use serde_json::{json, Value as JsonValue};
use std::collections::{HashMap, HashSet};
use std::ffi::CString;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MountUsage {
    pub mount_point: String,
    pub device: String,
    pub fs_type: String,
    pub total_bytes: u64,
    pub used_bytes: u64,
    pub avail_bytes: u64,
    pub used_percent: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawMount {
    pub device: String,
    pub mount_point: String,
    pub fs_type: String,
}

fn unescape_mount_path(raw: &str) -> String {
    raw.replace("\\040", " ")
        .replace("\\011", "\t")
        .replace("\\012", "\n")
        .replace("\\134", "\\")
}

/// Pure parser for `/proc/mounts`, filtering out pseudo/virtual filesystems.
pub fn parse_proc_mounts(text: &str) -> Vec<RawMount> {
    const SKIP_FS: &[&str] = &[
        "tmpfs",
        "devtmpfs",
        "squashfs",
        "overlay",
        "proc",
        "sysfs",
        "cgroup",
        "cgroup2",
        "debugfs",
        "tracefs",
        "securityfs",
        "pstore",
        "efivarfs",
        "autofs",
        "mqueue",
        "hugetlbfs",
        "devpts",
        "fusectl",
        "configfs",
        "bpf",
        "ramfs",
        "nsfs",
        "fuse.portal",
        "fuse.gvfsd-fuse",
    ];
    let mut out = Vec::new();
    let mut seen_mounts = HashSet::new();
    for line in text.lines() {
        let mut parts = line.split_whitespace();
        let (Some(dev), Some(mp_raw), Some(fstype)) = (parts.next(), parts.next(), parts.next()) else {
            continue;
        };
        if SKIP_FS.contains(&fstype) || !dev.starts_with('/') {
            continue;
        }
        let mp = unescape_mount_path(mp_raw);
        if !seen_mounts.insert(mp.clone()) {
            continue;
        }
        out.push(RawMount {
            device: dev.to_string(),
            mount_point: mp,
            fs_type: fstype.to_string(),
        });
    }
    out
}

fn statvfs_usage(mount: &str) -> Option<(u64, u64, u64)> {
    let cstr = CString::new(mount).ok()?;
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(cstr.as_ptr(), &mut st) } != 0 {
        return None;
    }
    let frsize = if st.f_frsize > 0 { st.f_frsize } else { st.f_bsize };
    let total = st.f_blocks.saturating_mul(frsize);
    let avail = st.f_bavail.saturating_mul(frsize);
    let free = st.f_bfree.saturating_mul(frsize);
    let used = total.saturating_sub(free);
    Some((total, used, avail))
}

fn read_trim(path: &Path) -> String {
    fs::read_to_string(path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

fn build_dev_symlink_map(dir: &str) -> HashMap<String, String> {
    let mut map = HashMap::new();
    let Ok(rd) = fs::read_dir(dir) else {
        return map;
    };
    for e in rd.flatten() {
        let key = e.file_name().to_string_lossy().into_owned();
        if let Ok(target) = fs::canonicalize(e.path()) {
            if let Some(dev_name) = target.file_name().and_then(|s| s.to_str()) {
                map.entry(dev_name.to_string()).or_insert(key);
            }
        }
    }
    map
}

fn infer_transport(dev_name: &str, sys_dir: &Path) -> &'static str {
    if dev_name.starts_with("nvme") {
        return "nvme";
    }
    if dev_name.starts_with("mmcblk") {
        return "mmc";
    }
    if let Ok(canon) = fs::canonicalize(sys_dir) {
        let s = canon.to_string_lossy();
        if s.contains("/usb") {
            return "usb";
        }
        if s.contains("/ata") || s.contains("/sata") {
            return "sata";
        }
        if s.contains("/virtio") {
            return "virtio";
        }
    }
    "sata"
}

/// Collect both filesystem usage (`mounts`, replacing `df`) and block topology
/// (`blockdevices`, replacing `lsblk -J`) natively from `/proc/mounts`, `statvfs`, and `/sys/block`.
pub fn collect_storage() -> JsonValue {
    let raw_mounts = parse_proc_mounts(&fs::read_to_string("/proc/mounts").unwrap_or_default());
    let mut mounts: Vec<MountUsage> = Vec::new();
    let mut dev_mounts: HashMap<String, Vec<String>> = HashMap::new();
    let mut dev_fstype: HashMap<String, String> = HashMap::new();

    for rm in raw_mounts {
        if let Ok(canon) = fs::canonicalize(&rm.device) {
            if let Some(kname) = canon.file_name().and_then(|s| s.to_str()) {
                dev_mounts
                    .entry(kname.to_string())
                    .or_default()
                    .push(rm.mount_point.clone());
                dev_fstype
                    .entry(kname.to_string())
                    .or_insert_with(|| rm.fs_type.clone());
            }
        }
        if let Some((total, used, avail)) = statvfs_usage(&rm.mount_point) {
            if total == 0 {
                continue;
            }
            let pct = ((used as f64 / total as f64) * 100.0).round().clamp(0.0, 100.0) as u64;
            mounts.push(MountUsage {
                mount_point: rm.mount_point,
                device: rm.device,
                fs_type: rm.fs_type,
                total_bytes: total,
                used_bytes: used,
                avail_bytes: avail,
                used_percent: pct,
            });
        }
    }

    let uuid_map = build_dev_symlink_map("/dev/disk/by-uuid");
    let label_map = build_dev_symlink_map("/dev/disk/by-label");
    let partlabel_map = build_dev_symlink_map("/dev/disk/by-partlabel");

    let mut blockdevices = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/block") {
        let mut names: Vec<String> = rd
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();

        for name in names {
            if name.starts_with("loop")
                || name.starts_with("ram")
                || name.starts_with("zram")
                || name.starts_with("fd")
                || name.starts_with("sr")
            {
                continue;
            }
            let sys_dir = PathBuf::from("/sys/block").join(&name);
            let sectors: u64 = read_trim(&sys_dir.join("size")).parse().unwrap_or(0);
            if sectors == 0 {
                continue;
            }
            let size_bytes = sectors.saturating_mul(512);
            let rota = read_trim(&sys_dir.join("queue/rotational")) == "1";
            let rm_flag = read_trim(&sys_dir.join("removable")) == "1";
            let log_sec: u64 = read_trim(&sys_dir.join("queue/logical_block_size"))
                .parse()
                .unwrap_or(512);
            let phy_sec: u64 = read_trim(&sys_dir.join("queue/physical_block_size"))
                .parse()
                .unwrap_or(512);
            let model = read_trim(&sys_dir.join("device/model"));
            let vendor = read_trim(&sys_dir.join("device/vendor"));
            let serial = read_trim(&sys_dir.join("device/serial"));
            let tran = infer_transport(&name, &sys_dir);

            let mut children = Vec::new();
            if let Ok(sub) = fs::read_dir(&sys_dir) {
                let mut part_names: Vec<String> = sub
                    .flatten()
                    .filter(|e| e.path().join("partition").is_file())
                    .map(|e| e.file_name().to_string_lossy().into_owned())
                    .collect();
                part_names.sort();
                for pname in part_names {
                    let pdir = sys_dir.join(&pname);
                    let psec: u64 = read_trim(&pdir.join("size")).parse().unwrap_or(0);
                    let pbytes = psec.saturating_mul(512);
                    let mps = dev_mounts.get(&pname).cloned().unwrap_or_default();
                    let fstype = dev_fstype.get(&pname).cloned().unwrap_or_default();
                    let uuid = uuid_map.get(&pname).cloned().unwrap_or_default();
                    let label = label_map.get(&pname).cloned().unwrap_or_default();
                    let partlabel = partlabel_map.get(&pname).cloned().unwrap_or_default();
                    children.push(json!({
                        "name": pname,
                        "kname": pname,
                        "path": format!("/dev/{pname}"),
                        "type": "part",
                        "size": pbytes,
                        "fstype": if fstype.is_empty() { JsonValue::Null } else { JsonValue::String(fstype) },
                        "mountpoints": mps,
                        "uuid": if uuid.is_empty() { JsonValue::Null } else { JsonValue::String(uuid) },
                        "label": if label.is_empty() { JsonValue::Null } else { JsonValue::String(label) },
                        "partlabel": if partlabel.is_empty() { JsonValue::Null } else { JsonValue::String(partlabel) },
                        "pkname": name,
                    }));
                }
            }

            let root_mps = dev_mounts.get(&name).cloned().unwrap_or_default();
            let root_fs = dev_fstype.get(&name).cloned().unwrap_or_default();
            blockdevices.push(json!({
                "name": name,
                "kname": name,
                "path": format!("/dev/{name}"),
                "type": "disk",
                "size": size_bytes,
                "fstype": if root_fs.is_empty() { JsonValue::Null } else { JsonValue::String(root_fs) },
                "mountpoints": root_mps,
                "uuid": uuid_map.get(&name).cloned(),
                "label": label_map.get(&name).cloned(),
                "model": if model.is_empty() { JsonValue::Null } else { JsonValue::String(model) },
                "vendor": if vendor.is_empty() { JsonValue::Null } else { JsonValue::String(vendor) },
                "serial": if serial.is_empty() { JsonValue::Null } else { JsonValue::String(serial) },
                "rota": rota,
                "tran": tran,
                "hotplug": rm_flag,
                "rm": rm_flag,
                "log-sec": log_sec,
                "phy-sec": phy_sec,
                "children": children,
            }));
        }
    }

    json!({
        "type": "storage",
        "mounts": mounts,
        "blockdevices": blockdevices,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_mounts_and_filters_pseudo() {
        let sample = "\
proc /proc proc rw,nosuid 0 0
tmpfs /tmp tmpfs rw 0 0
/dev/nvme0n1p2 / btrfs rw,relatime 0 0
/dev/nvme0n1p1 /boot/efi vfat rw 0 0
/dev/sda1 /mnt/My\\040Drive ext4 rw 0 0
";
        let res = parse_proc_mounts(sample);
        assert_eq!(res.len(), 3);
        assert_eq!(res[0].mount_point, "/");
        assert_eq!(res[1].fs_type, "vfat");
        assert_eq!(res[2].mount_point, "/mnt/My Drive");
    }
}
