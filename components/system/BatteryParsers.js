.pragma library
.import "../translations/I18nCore.js" as I18nCore

// Pure parsing/normalisation helpers for /sys/class/power_supply snapshots.
// Kernel power_supply ABI units: energy_* uWh, charge_* uAh, power_now uW,
// current_now uA, voltage_now uV, temp tenths of degree Celsius.

function num(v) {
    if (v === undefined || v === null) return null
    var s = String(v).trim()
    if (s === "") return null
    var n = Number(s)
    return isFinite(n) ? n : null
}

function positive(v) {
    var n = num(v)
    return (n !== null && n > 0) ? n : null
}

function text(v) {
    return v === undefined || v === null ? "" : String(v).trim()
}

function parseBlocks(snapshotText) {
    var lines = String(snapshotText || "").split(/\r?\n/)
    var supplies = []
    var cur = null
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i]
        if (line === "") continue
        if (line.indexOf("BEGIN\t") === 0) {
            cur = { name: line.substring(6), raw: {} }
            continue
        }
        if (line === "END") {
            if (cur) supplies.push(cur)
            cur = null
            continue
        }
        if (!cur) continue
        var idx = line.indexOf("\t")
        if (idx < 0) continue
        cur.raw[line.substring(0, idx)] = line.substring(idx + 1)
    }
    return supplies
}

function isSystemBattery(raw) {
    if (text(raw.type).toLowerCase() !== "battery") return false
    var present = text(raw.present)
    if (present !== "" && present === "0") return false
    var scope = text(raw.scope).toLowerCase()
    if (scope !== "" && scope !== "system") return false
    var p = text(raw.path).toLowerCase()
    // Older kernels without `scope`: ignore HID/USB/Bluetooth peripherals.
    if (scope === "" && (p.indexOf("/hid") >= 0 || p.indexOf("/usb") >= 0
            || p.indexOf("/bluetooth") >= 0))
        return false
    return true
}

function normalizeStatus(rawStatus) {
    var s = text(rawStatus)
    if (s === "Charging" || s === "Discharging" || s === "Full"
            || s === "Not charging" || s === "Unknown")
        return s
    return "Unknown"
}

function validTemp(raw) {
    var t = num(raw)
    if (t === null) return null
    var c = t / 10.0
    if (c < -30 || c > 120) return null
    return c
}

function estimateHours(status, eNowWh, eFullWh, powerW, cNowMah, cFullMah, currentA) {
    var hours = null
    if (status === "Discharging") {
        if (eNowWh !== null && eNowWh > 0 && powerW !== null && powerW > 0.001)
            hours = eNowWh / powerW
        else if (cNowMah !== null && cNowMah > 0 && currentA !== null && currentA > 0.000001)
            hours = (cNowMah / 1000.0) / currentA
    } else if (status === "Charging") {
        if (eNowWh !== null && eFullWh !== null && eFullWh > eNowWh
                && powerW !== null && powerW > 0.001)
            hours = (eFullWh - eNowWh) / powerW
        else if (cNowMah !== null && cFullMah !== null && cFullMah > cNowMah
                 && currentA !== null && currentA > 0.000001)
            hours = ((cFullMah - cNowMah) / 1000.0) / currentA
    }
    if (hours === null || !isFinite(hours) || hours < 0.02 || hours > 100)
        return null
    return hours
}

function makeBattery(supply) {
    var r = supply.raw
    var status = normalizeStatus(r.status)
    var voltageV = positive(r.voltage_now) !== null ? positive(r.voltage_now) / 1000000.0 : null

    var eNow = positive(r.energy_now) !== null ? positive(r.energy_now) / 1000000.0 : null
    var eFull = positive(r.energy_full) !== null ? positive(r.energy_full) / 1000000.0 : null
    var eDesign = positive(r.energy_full_design) !== null ? positive(r.energy_full_design) / 1000000.0 : null
    var cNow = positive(r.charge_now) !== null ? positive(r.charge_now) / 1000.0 : null
    var cFull = positive(r.charge_full) !== null ? positive(r.charge_full) / 1000.0 : null
    var cDesign = positive(r.charge_full_design) !== null ? positive(r.charge_full_design) / 1000.0 : null

    // Derive Wh from charge + voltage when the battery uses charge_* only.
    var eNowWh = eNow
    var eFullWh = eFull
    var eDesignWh = eDesign
    if (eNowWh === null && cNow !== null && voltageV !== null)
        eNowWh = (cNow / 1000.0) * voltageV
    if (eFullWh === null && cFull !== null && voltageV !== null)
        eFullWh = (cFull / 1000.0) * voltageV
    if (eDesignWh === null && cDesign !== null && voltageV !== null)
        eDesignWh = (cDesign / 1000.0) * voltageV

    var useWh = (eNow !== null || eFull !== null || eDesign !== null
                 || eNowWh !== null || eFullWh !== null || eDesignWh !== null)
    var capacityUnit = useWh ? "Wh" : "mAh"

    var cap = num(r.capacity)
    if (cap === null || cap < 0 || cap > 100) {
        cap = null
        if (eNowWh !== null && eFullWh !== null && eFullWh > 0)
            cap = Math.max(0, Math.min(100, eNowWh / eFullWh * 100))
        else if (cNow !== null && cFull !== null && cFull > 0)
            cap = Math.max(0, Math.min(100, cNow / cFull * 100))
    }

    var powerW = num(r.power_now)
    if (powerW !== null) powerW = powerW >= 0 ? powerW / 1000000.0 : null
    var currentA = num(r.current_now)
    currentA = currentA !== null ? Math.abs(currentA) / 1000000.0 : null
    if (powerW === null && currentA !== null && voltageV !== null)
        powerW = currentA * voltageV
    if (currentA === null && powerW !== null && voltageV !== null && powerW > 0)
        currentA = powerW / voltageV

    var health = null
    if (eFull !== null && eDesign !== null && eDesign > 0)
        health = eFull / eDesign * 100.0
    else if (cFull !== null && cDesign !== null && cDesign > 0)
        health = cFull / cDesign * 100.0
    if (health !== null && (health < 50 || health > 120))
        health = null
    if (health !== null)
        health = Math.max(0, Math.min(100, health))

    var cycles = num(r.cycle_count)
    if (cycles !== null && (cycles < 0 || cycles > 1000000)) cycles = null

    var temp = validTemp(r.temp)
    var hours = estimateHours(status, eNowWh, eFullWh, powerW, cNow, cFull, currentA)

    return {
        name: supply.name,
        status: status,
        percentage: cap,
        powerW: powerW,
        voltageV: voltageV,
        currentA: currentA,
        capacityUnit: capacityUnit,
        nowDisplay: useWh ? eNowWh : cNow,
        fullDisplay: useWh ? eFullWh : cFull,
        designDisplay: useWh ? eDesignWh : cDesign,
        energyNowWh: eNowWh,
        energyFullWh: eFullWh,
        energyDesignWh: eDesignWh,
        chargeNowMah: cNow,
        chargeFullMah: cFull,
        chargeDesignMah: cDesign,
        healthPercent: health,
        wearPercent: health !== null ? Math.max(0, 100.0 - health) : null,
        cycles: cycles,
        temperatureC: temp,
        timeRemainingHours: hours,
        manufacturer: text(r.manufacturer),
        model: text(r.model_name),
        technology: text(r.technology)
    }
}

function aggregateStatus(statuses, acOnline) {
    if (statuses.indexOf("Charging") >= 0) return "Charging"
    var allFull = statuses.length > 0
    for (var i = 0; i < statuses.length; ++i)
        if (statuses[i] !== "Full") allFull = false
    if (allFull) return "Full"
    if (statuses.indexOf("Discharging") >= 0) return "Discharging"
    if (statuses.indexOf("Not charging") >= 0) return "Not charging"
    if (acOnline) return "AC"
    return "Unknown"
}

function sum(arr, key) {
    var total = 0, any = false
    for (var i = 0; i < arr.length; ++i) {
        var v = arr[i][key]
        if (v !== null && v !== undefined && isFinite(v)) {
            total += v
            any = true
        }
    }
    return any ? total : null
}

function analyzeSnapshot(snapshotText) {
    var supplies = parseBlocks(snapshotText)
    var rawBatteries = []
    var acOnline = false
    var acDetected = false
    for (var i = 0; i < supplies.length; ++i) {
        var s = supplies[i]
        var type = text(s.raw.type).toLowerCase()
        if (type === "mains" || type === "usb") {
            acDetected = true
            if (text(s.raw.online) === "1") acOnline = true
        }
        if (isSystemBattery(s.raw))
            rawBatteries.push(s)
    }

    var batteries = []
    for (var b = 0; b < rawBatteries.length; ++b)
        batteries.push(makeBattery(rawBatteries[b]))

    if (batteries.length === 0) {
        return {
            detected: true,
            hasBattery: false,
            batteries: [],
            batteryCount: 0,
            status: "Unknown",
            acOnline: acOnline,
            acDetected: acDetected,
            percentage: null,
            powerW: null,
            voltageV: null,
            currentA: null,
            capacityUnit: "",
            capacityNow: null,
            capacityFull: null,
            capacityDesign: null,
            healthPercent: null,
            wearPercent: null,
            cycles: null,
            temperatureC: null,
            timeRemainingHours: null,
            manufacturer: "",
            model: "",
            technology: ""
        }
    }

    var isWh = false
    for (var u = 0; u < batteries.length; ++u)
        if (batteries[u].capacityUnit === "Wh") isWh = true

    var totalNow = sum(batteries, isWh ? "energyNowWh" : "chargeNowMah")
    var totalFull = sum(batteries, isWh ? "energyFullWh" : "chargeFullMah")
    var totalDesign = sum(batteries, isWh ? "energyDesignWh" : "chargeDesignMah")

    var pct = null
    if (totalNow !== null && totalFull !== null && totalFull > 0)
        pct = totalNow / totalFull * 100.0
    else {
        var weighted = 0, weight = 0
        for (var w = 0; w < batteries.length; ++w) {
            var bcap = batteries[w].percentage
            var bw = batteries[w].fullDisplay !== null ? batteries[w].fullDisplay : 1
            if (bcap !== null) { weighted += bcap * bw; weight += bw }
        }
        if (weight > 0) pct = weighted / weight
    }
    if (pct !== null) pct = Math.max(0, Math.min(100, pct))

    var statuses = []
    for (var st = 0; st < batteries.length; ++st) statuses.push(batteries[st].status)
    var status = aggregateStatus(statuses, acOnline)
    var powerW = sum(batteries, "powerW")
    var voltageV = batteries.length === 1 ? batteries[0].voltageV : null
    var currentA = batteries.length === 1 ? batteries[0].currentA : null

    var health = null
    if (totalFull !== null && totalDesign !== null && totalDesign > 0)
        health = totalFull / totalDesign * 100.0
    if (health !== null && (health < 50 || health > 120)) health = null
    if (health !== null) health = Math.max(0, Math.min(100, health))

    var totalEnergyNowWh = sum(batteries, "energyNowWh")
    var totalEnergyFullWh = sum(batteries, "energyFullWh")
    var totalChargeNowMah = sum(batteries, "chargeNowMah")
    var totalChargeFullMah = sum(batteries, "chargeFullMah")
    var hours = null
    if (batteries.length === 1)
        hours = batteries[0].timeRemainingHours
    else
        hours = estimateHours(status, totalEnergyNowWh, totalEnergyFullWh, powerW,
                             totalChargeNowMah, totalChargeFullMah, currentA)

    var cycles = sum(batteries, "cycles")
    var tempVals = []
    for (var t = 0; t < batteries.length; ++t)
        if (batteries[t].temperatureC !== null) tempVals.push(batteries[t].temperatureC)
    var temp = tempVals.length === 1 ? tempVals[0] : null
    if (tempVals.length > 1) {
        var ts = 0
        for (var tt = 0; tt < tempVals.length; ++tt) ts += tempVals[tt]
        temp = ts / tempVals.length
    }

    return {
        detected: true,
        hasBattery: true,
        batteries: batteries,
        batteryCount: batteries.length,
        percentage: pct !== null ? Math.round(pct) : null,
        status: status,
        acOnline: acOnline,
        acDetected: acDetected,
        powerW: powerW,
        voltageV: voltageV,
        currentA: currentA,
        capacityUnit: isWh ? "Wh" : "mAh",
        capacityNow: totalNow,
        capacityFull: totalFull,
        capacityDesign: totalDesign,
        healthPercent: health,
        wearPercent: health !== null ? Math.max(0, 100.0 - health) : null,
        cycles: cycles,
        temperatureC: temp,
        timeRemainingHours: hours,
        manufacturer: batteries.length === 1 ? batteries[0].manufacturer : "",
        model: batteries.length === 1 ? batteries[0].model : "",
        technology: batteries.length === 1 ? batteries[0].technology : ""
    }
}

function formatDuration(hours) {
    if (hours === null || hours === undefined || !isFinite(hours) || hours <= 0)
        return ""
    var totalMin = Math.round(hours * 60)
    if (totalMin < 1) return ""
    var h = Math.floor(totalMin / 60)
    var m = totalMin % 60
    if (h <= 0)
        return I18nCore.t("system.batteryparsers.duration_min", { minutes: m })
    return I18nCore.t("system.batteryparsers.duration_hm", {
        hours: h,
        minutes: (m < 10 ? "0" : "") + m
    })
}
