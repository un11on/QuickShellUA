.pragma library

// VersionUtil — pure semantic-version helpers shared by the About page,
// AppVersion and the update checker. No I/O and no QML dependencies.

function parseVersion(raw) {
    if (raw === null || raw === undefined)
        return null
    var s = String(raw).trim()
    if (s === "")
        return null
    if (s.charAt(0) === "v" || s.charAt(0) === "V")
        s = s.substring(1)
    var plus = s.indexOf("+")
    if (plus >= 0)
        s = s.substring(0, plus)
    var dash = s.indexOf("-")
    var core = dash >= 0 ? s.substring(0, dash) : s
    var pre = dash >= 0 ? s.substring(dash + 1) : ""
    var parts = core.split(".")
    if (parts.length < 1 || parts.length > 3)
        return null
    var nums = []
    for (var i = 0; i < parts.length; ++i) {
        if (!/^\d+$/.test(parts[i]))
            return null
        var n = parseInt(parts[i], 10)
        if (!isFinite(n) || n < 0)
            return null
        nums.push(n)
    }
    while (nums.length < 3)
        nums.push(0)
    if (pre !== "" && !/^[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*$/.test(pre))
        return null
    return { major: nums[0], minor: nums[1], patch: nums[2], prerelease: pre }
}

function formatVersion(version) {
    if (!version)
        return ""
    return version.major + "." + version.minor + "." + version.patch
            + (version.prerelease ? "-" + version.prerelease : "")
}

function normalizeVersion(raw) {
    var parsed = parseVersion(raw)
    return parsed ? formatVersion(parsed) : ""
}

function _comparePrerelease(a, b) {
    if (a === "" && b === "")
        return 0
    if (a === "")
        return 1
    if (b === "")
        return -1
    var as = a.split(".")
    var bs = b.split(".")
    var count = Math.max(as.length, bs.length)
    for (var i = 0; i < count; ++i) {
        if (i >= as.length)
            return -1
        if (i >= bs.length)
            return 1
        var x = as[i]
        var y = bs[i]
        var xn = /^\d+$/.test(x)
        var yn = /^\d+$/.test(y)
        if (xn && yn) {
            var d = parseInt(x, 10) - parseInt(y, 10)
            if (d !== 0)
                return d < 0 ? -1 : 1
        } else if (xn) {
            return -1
        } else if (yn) {
            return 1
        } else if (x !== y) {
            return x < y ? -1 : 1
        }
    }
    return 0
}

// Returns -1, 0, 1, or null when either value is not a valid version.
function compareVersions(a, b) {
    var va = typeof a === "string" ? parseVersion(a) : a
    var vb = typeof b === "string" ? parseVersion(b) : b
    if (!va || !vb)
        return null
    if (va.major !== vb.major)
        return va.major < vb.major ? -1 : 1
    if (va.minor !== vb.minor)
        return va.minor < vb.minor ? -1 : 1
    if (va.patch !== vb.patch)
        return va.patch < vb.patch ? -1 : 1
    return _comparePrerelease(va.prerelease, vb.prerelease)
}

function isNewer(candidate, current) {
    var result = compareVersions(candidate, current)
    return result !== null && result > 0
}

// Selects the highest published, non-draft, non-prerelease, stable semver
// release from the GitHub Releases API response array.
function selectLatestStableRelease(releases) {
    if (!Array.isArray(releases))
        return null
    var best = null
    for (var i = 0; i < releases.length; ++i) {
        var release = releases[i]
        if (!release || release.draft === true || release.prerelease === true)
            continue
        var tag = String(release.tag_name || "").trim()
        var parsed = parseVersion(tag)
        if (!parsed || parsed.prerelease !== "")
            continue
        if (best === null || compareVersions(parsed, best.parsed) > 0) {
            var url = String(release.html_url || "").trim()
            if (!/^https:\/\/github\.com\/un11on\/QuickShellUA\/releases\//.test(url))
                url = "https://github.com/un11on/QuickShellUA/releases/tag/" + encodeURIComponent(tag)
            best = {
                version: formatVersion(parsed),
                tag: tag,
                url: url,
                name: String(release.name || tag),
                publishedAt: String(release.published_at || ""),
                parsed: parsed
            }
        }
    }
    if (!best)
        return null
    return {
        version: best.version,
        tag: best.tag,
        url: best.url,
        name: best.name,
        publishedAt: best.publishedAt
    }
}
