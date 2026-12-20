.pragma library
.import "../translations/I18nCore.js" as I18nCore

// Pure parsers for lsblk JSON, df output and read-only smartctl JSON.
// No shell evaluation or destructive commands are performed here.

function num(v) {
    if (v === null || v === undefined) return null
    var n = Number(v)
    return isFinite(n) ? n : null
}

function str(v) {
    return v === null || v === undefined ? "" : String(v).trim()
}

function cleanMounts(list) {
    var out = []
    if (!list || !list.length) return out
    for (var i = 0; i < list.length; ++i) {
        var m = str(list[i])
        if (m !== "" && out.indexOf(m) < 0)
            out.push(m)
    }
    return out
}

function isRealMount(m) {
    return m.length > 0 && (m.charAt(0) === "/" || m === "[SWAP]")
}

function isPhysicalDisk(node) {
    if (!node || str(node.type) !== "disk") return false
    var name = str(node.name)
    if (name === "") return false
    if (/^(zram|loop|ram|fd|sr)[0-9]/.test(name)) return false
    return true
}

function collectFilesystems(node, chain, out) {
    if (!node) return
    var fstype = str(node.fstype)
    var mounts = cleanMounts(node.mountpoints).filter(isRealMount)
    if (fstype !== "" && (mounts.length > 0 || node.uuid || fstype !== "")) {
        // Skip bare member containers (crypto/LVM/RAID) when they have no FS;
        // their mounted children are collected below.
        var isContainer = fstype === "crypto_LUKS" || fstype === "LVM2_member"
            || fstype === "lvm2" || fstype === "linux_raid_member"
            || fstype === "zfs_member"
        if (!isContainer) {
            out.push({
                name: str(node.name),
                path: str(node.path),
                fstype: fstype,
                uuid: str(node.uuid),
                label: str(node.label),
                mountpoints: mounts,
                chain: chain.slice()
            })
        }
    }
    var ch = node.children || []
    for (var i = 0; i < ch.length; ++i) {
        var c = ch[i]
        var next = chain.slice()
        if (str(c.type) !== "part")
            next.push(str(c.type) + ":" + str(c.name))
        collectFilesystems(c, next, out)
    }
}

function uniqueFilesystems(fsList) {
    var out = []
    var seen = {}
    for (var i = 0; i < fsList.length; ++i) {
        var f = fsList[i]
        var key = f.uuid ? ("uuid:" + f.uuid) : (f.name + "|" + f.fstype)
        if (seen[key]) {
            // Same filesystem mounted at multiple mountpoints: merge mounts.
            var existing = seen[key]
            for (var m = 0; m < f.mountpoints.length; ++m)
                if (existing.mountpoints.indexOf(f.mountpoints[m]) < 0)
                    existing.mountpoints.push(f.mountpoints[m])
            continue
        }
        var copy = {
            name: f.name, path: f.path, fstype: f.fstype, uuid: f.uuid,
            label: f.label, mountpoints: f.mountpoints ? f.mountpoints.slice() : [],
            chain: f.chain ? f.chain.slice() : []
        }
        seen[key] = copy
        out.push(copy)
    }
    return out
}

function fsEffective(node) {
    // Prefer a mounted/nested filesystem over the partition's own raw marker.
    var fs = []
    collectFilesystems(node, [], fs)
    fs = uniqueFilesystems(fs)
    if (fs.length > 0) return fs[0].fstype
    return str(node.fstype)
}

function buildSegment(node, parentName) {
    var fsList = []
    collectFilesystems(node, [], fsList)
    fsList = uniqueFilesystems(fsList)
    var mounts = []
    for (var f = 0; f < fsList.length; ++f)
        for (var m = 0; m < fsList[f].mountpoints.length; ++m)
            if (mounts.indexOf(fsList[f].mountpoints[m]) < 0)
                mounts.push(fsList[f].mountpoints[m])
    if (mounts.length === 0) {
        var ownMounts = cleanMounts(node.mountpoints).filter(isRealMount)
        for (var om = 0; om < ownMounts.length; ++om)
            if (mounts.indexOf(ownMounts[om]) < 0) mounts.push(ownMounts[om])
    }
    var chain = []
    var children = node.children || []
    for (var c = 0; c < children.length; ++c) {
        var ch = children[c]
        chain.push({ type: str(ch.type), name: str(ch.name), fstype: str(ch.fstype) })
    }
    var effective = fsList.length > 0 ? fsList[0].fstype : str(node.fstype)
    return {
        kind: str(node.type) || "part",
        name: str(node.name),
        path: str(node.path),
        size: num(node.size) || 0,
        fstype: effective,
        rawFstype: str(node.fstype),
        mountpoints: mounts,
        uuid: str(node.uuid) || (fsList.length > 0 ? str(fsList[0].uuid) : ""),
        partType: str(node.parttypename),
        partLabel: str(node.partlabel) || str(node.label),
        partFlags: str(node.partflags),
        parent: parentName,
        filesystems: fsList,
        chain: chain,
        usage: null,
        usedBytes: null,
        availBytes: null,
        usedPercent: null,
        unallocated: false
    }
}

function buildDisk(node) {
    var name = str(node.name)
    var size = num(node.size) || 0
    var kind = "ssd"
    var tran = str(node.tran).toLowerCase()
    if (tran === "nvme" || name.indexOf("nvme") === 0) kind = "nvme"
    else if (tran === "usb" || node.hotplug === true || node.rm === true) kind = "usb"
    else if (node.rota === true) kind = "hdd"

    var children = node.children || []
    var segments = []
    var allocated = 0
    for (var i = 0; i < children.length; ++i) {
        var c = children[i]
        var csize = num(c.size) || 0
        if (csize <= 0) continue
        allocated += csize
        segments.push(buildSegment(c, name))
    }

    var ownFs = str(node.fstype)
    if (segments.length === 0 && ownFs !== "") {
        // Filesystem directly on the whole disk.
        var whole = buildSegment(node, name)
        whole.kind = "diskfs"
        segments.push(whole)
        allocated = size
    }

    var free = Math.max(0, size - allocated)
    if (free > 1024 * 1024 || (segments.length === 0 && size > 0)) {
        segments.push({
            kind: "free", name: "unallocated", path: "", size: free,
            fstype: "", rawFstype: "", mountpoints: [], uuid: "",
            partType: "", partLabel: "", partFlags: "", parent: name,
            filesystems: [], chain: [], usage: null, usedBytes: null,
            availBytes: null, usedPercent: null, unallocated: true
        })
    }

    return {
        name: name,
        path: str(node.path) || ("/dev/" + name),
        model: str(node.model) || name,
        vendor: str(node.vendor),
        serial: str(node.serial),
        size: size,
        kind: kind,
        rotational: node.rota === true,
        interface: str(node.tran).toUpperCase(),
        sectorSize: num(node["log-sec"]) || num(node["phy-sec"]),
        hotplug: node.hotplug === true || node.rm === true,
        transport: str(node.tran),
        ptType: str(node.pttype),
        segments: segments,
        usedBytes: null,
        availBytes: null,
        usedPercent: null,
        mountedCount: 0
    }
}

function parseLsblk(text) {
    var parsed = null
    try { parsed = JSON.parse(String(text || "")) } catch (e) { parsed = null }
    if (!parsed || !parsed.blockdevices || !parsed.blockdevices.length)
        return []
    var out = []
    for (var i = 0; i < parsed.blockdevices.length; ++i) {
        var node = parsed.blockdevices[i]
        if (isPhysicalDisk(node))
            out.push(buildDisk(node))
    }
    out.sort(function(a, b) { return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0) })
    return out
}

function preferredMount(mounts, dfMap) {
    if (!mounts || !mounts.length) return ""
    if (mounts.indexOf("/") >= 0 && dfMap["/"]) return "/"
    for (var i = 0; i < mounts.length; ++i)
        if (dfMap[mounts[i]]) return mounts[i]
    return ""
}

function mergeUsage(disks, dfList) {
    var dfMap = {}
    for (var i = 0; i < (dfList || []).length; ++i) {
        var d = dfList[i]
        if (d && d.mountPoint)
            dfMap[d.mountPoint] = d
    }
    var result = []
    for (var di = 0; di < (disks || []).length; ++di) {
        var src = disks[di]
        var disk = JSON.parse(JSON.stringify(src))
        var diskUsed = 0, diskAvail = 0, mountedFs = 0
        var seenFs = {}
        var totalUsedPct = null
        for (var si = 0; si < disk.segments.length; ++si) {
            var seg = disk.segments[si]
            var segUsed = 0, segAvail = 0, segHasUsage = false
            var segMounts = []
            for (var fi = 0; fi < seg.filesystems.length; ++fi) {
                var fs = seg.filesystems[fi]
                var key = fs.uuid ? ("uuid:" + fs.uuid) : (fs.name + "|" + fs.fstype)
                var mp = preferredMount(fs.mountpoints, dfMap)
                fs.usage = null
                if (mp !== "") {
                    var u = dfMap[mp]
                    fs.usage = {
                        mountPoint: mp,
                        totalBytes: Number(u.totalBytes) || 0,
                        usedBytes: Number(u.usedBytes) || 0,
                        availBytes: Number(u.availBytes) || 0,
                        usedPercent: Number(u.usedPercent) || 0
                    }
                    if (!seg.usage) seg.usage = fs.usage
                    if (!seenFs[key]) {
                        seenFs[key] = true
                        diskUsed += fs.usage.usedBytes
                        diskAvail += fs.usage.availBytes
                        mountedFs++
                        segUsed += fs.usage.usedBytes
                        segAvail += fs.usage.availBytes
                        segHasUsage = true
                    }
                }
            }
            // Mounts can exist on the segment itself even if no FS object was built.
            if (!segHasUsage && seg.mountpoints.length > 0) {
                var smp = preferredMount(seg.mountpoints, dfMap)
                if (smp !== "") {
                    var su = dfMap[smp]
                    seg.usage = {
                        mountPoint: smp,
                        totalBytes: Number(su.totalBytes) || 0,
                        usedBytes: Number(su.usedBytes) || 0,
                        availBytes: Number(su.availBytes) || 0,
                        usedPercent: Number(su.usedPercent) || 0
                    }
                    segUsed = seg.usage.usedBytes
                    segAvail = seg.usage.availBytes
                    segHasUsage = true
                    diskUsed += segUsed
                    diskAvail += segAvail
                    mountedFs++
                }
            }
            if (segHasUsage) {
                seg.usedBytes = segUsed
                seg.availBytes = segAvail
                seg.usedPercent = seg.size > 0 ? Math.max(0, Math.min(100, segUsed / seg.size * 100)) : null
                // seg.usage already points to the primary filesystem's df entry
            }
            // Total FS utilization relative to partition size is more stable
            // than summing percentage across partitions.
        }
        disk.mountedCount = mountedFs
        if (mountedFs > 0) {
            disk.usedBytes = diskUsed
            disk.availBytes = diskAvail
            disk.usedPercent = disk.size > 0
                ? Math.max(0, Math.min(100, diskUsed / disk.size * 100)) : null
        }
        result.push(disk)
    }
    return result
}

function smartNumber(v) {
    if (v === null || v === undefined) return null
    if (typeof v === "object") return num(v.value)
    return num(v)
}

function firstInt(s) {
    var m = String(s || "").match(/-?[0-9]+/)
    return m ? Number(m[0]) : null
}

function parseSmartJson(text, exitCode) {
    var obj = null
    try { obj = JSON.parse(String(text || "")) } catch (e) { obj = null }
    if (!obj) {
        return { available: false, reasonKey: "system.diskparsers.smart_unavailable_smartctl_missing_or_no_acc" }
    }
    var out = {
        available: false,
        protocol: "",
        healthPassed: null,
        criticalWarning: null,
        availableSpare: null,
        percentageUsed: null,
        dataUnitsRead: null,
        dataUnitsWritten: null,
        dataUnitsReadTB: null,
        dataUnitsWrittenTB: null,
        powerOnHours: null,
        unsafeShutdowns: null,
        mediaErrors: null,
        numErrLogEntries: null,
        reallocatedSectors: null,
        wearRemaining: null,
        temperatureC: null,
        reasonKey: ""
    }

    var nvme = obj.nvme_smart_health_information_log
    if (nvme) {
        out.available = true
        out.protocol = "NVMe"
        out.criticalWarning = smartNumber(nvme.critical_warning)
        out.availableSpare = smartNumber(nvme.available_spare)
        out.percentageUsed = smartNumber(nvme.percentage_used)
        out.dataUnitsRead = smartNumber(nvme.data_units_read)
        out.dataUnitsWritten = smartNumber(nvme.data_units_written)
        if (out.dataUnitsRead !== null) out.dataUnitsReadTB = out.dataUnitsRead * 512000 / 1e12
        if (out.dataUnitsWritten !== null) out.dataUnitsWrittenTB = out.dataUnitsWritten * 512000 / 1e12
        out.powerOnHours = smartNumber(nvme.power_on_hours)
        out.unsafeShutdowns = smartNumber(nvme.unsafe_shutdowns)
        out.mediaErrors = smartNumber(nvme.media_errors)
        out.numErrLogEntries = smartNumber(nvme.num_err_log_entries)
        var nt = smartNumber(nvme.temperature)
        if (nt !== null && nt > -40 && nt < 150) out.temperatureC = nt
    }

    var table = obj.ata_smart_attributes && obj.ata_smart_attributes.table
    if (table && table.length) {
        out.available = true
        if (out.protocol === "") out.protocol = "ATA/SATA"
        var byId = {}
        for (var i = 0; i < table.length; ++i) {
            var a = table[i]
            if (a && a.id !== undefined) byId[Number(a.id)] = a
        }
        function rawVal(id) {
            var a = byId[id]
            if (!a || !a.raw) return null
            var n = smartNumber(a.raw.value)
            if (n !== null) return n
            return firstInt(a.raw.string)
        }
        var realloc = rawVal(5)
        if (realloc !== null) out.reallocatedSectors = realloc
        var poh = rawVal(9)
        if (poh !== null) out.powerOnHours = poh
        var temp = rawVal(194)
        if (temp !== null) {
            // Some drives encode min/max in higher bytes; low byte is current.
            var tc = temp > 255 ? (temp & 0xff) : temp
            if (tc > -40 && tc < 150) out.temperatureC = tc
        }
        for (var widx = 0; widx < [177, 231, 233].length; ++widx) {
            var wid = [177, 231, 233][widx]
            if (byId[wid]) {
                var w = rawVal(wid)
                if (w !== null && w >= 0 && w <= 100) { out.wearRemaining = w; break }
            }
        }
        var media = 0, anyMedia = false
        var ids = [187, 198, 201]
        for (var mi = 0; mi < ids.length; ++mi) {
            var mv = rawVal(ids[mi])
            if (mv !== null) { media += mv; anyMedia = true }
        }
        if (anyMedia) out.mediaErrors = media
    }

    if (obj.smart_status && typeof obj.smart_status.passed === "boolean")
        out.healthPassed = obj.smart_status.passed

    if (!out.available) {
        out.reasonKey = "system.diskparsers.smart_unavailable_utility_missing_insufficie"
    }
    return out
}
