.pragma library

// ============================================================================
// LyricsProviders — адаптери джерел тексту пісні для LyricsEngine.
//
// Реалізовані лише публічні, задокументовані та придатні для клієнтського
// використання API:
//   • LRCLIB (https://lrclib.net/docs) — без ключа, LRC + plain + lyricsfile
//     з по-словесною синхронізацією; ліміти ~45/90/хв на IP; потрібен
//     ідентифікуючий User-Agent / X-User-Agent; підтримує Retry-After.
//   • Megalobiz (https://megalobiz.com/developers) — офіційний публічний API,
//     без ключа (30/хв, 1000/день на IP; безкоштовний ключ підвищує ліміти);
//     LRC-синхронізація; для персонального/некомерційного використання,
//     потрібне посилання на сторінку lrc (sourceUrl) при показі.
//   • lyrics.ovh (https://github.com/NTag/lyrics.ovh) — без ключа, plain.
//
// Musixmatch/Genius/Tencent/NetEase не додані: перші два вимагають ключа/
// реєстрації (Genius API взагалі не віддає текст), останні не мають
// офіційного публічного API. Деталі — у звіті.
// ============================================================================

var USER_AGENT = "QuickShellUA/2.0 (desktop lyrics client)"

function enc(value) {
    return encodeURIComponent(String(value === undefined || value === null ? "" : value))
}

function headersFor(provider) {
    if (provider === "lrclib")
        return { "X-User-Agent": USER_AGENT, "User-Agent": USER_AGENT }
    if (provider === "megalobiz")
        return { "User-Agent": USER_AGENT, "Accept": "application/json" }
    if (provider === "lyrics.ovh")
        return { "User-Agent": USER_AGENT }
    return {}
}

// ---------------------------------------------------------------------------
// LRCLIB
// ---------------------------------------------------------------------------
function lrclibGetUrl(meta, detailed) {
    var url = "https://lrclib.net/api/get?artist_name=" + enc(meta.artist)
            + "&track_name=" + enc(meta.title)
    if (detailed) {
        if (meta.album)
            url += "&album_name=" + enc(meta.album)
        var dur = Number(meta.duration)
        if (isFinite(dur) && dur > 0 && dur <= 3600)
            url += "&duration=" + String(Math.round(dur))
    }
    return url
}

function lrclibSearchUrl(meta) {
    return "https://lrclib.net/api/search?track_name=" + enc(meta.title)
            + "&artist_name=" + enc(meta.artist)
}

function isWordSyncedRecord(record, synced) {
    if (record.hasWordSync === true)
        return true
    if (synced && /<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/.test(synced))
        return true
    var lf = String(record.lyricsfile || "")
    // YAML lyricsfile: наявність секції words у рядках.
    if (lf && /(^|\n)\s*words:\s*(\n|$)/.test(lf))
        return true
    return false
}

function parseLrclibJson(body) {
    var data = null
    try {
        data = JSON.parse(String(body || ""))
    } catch (e) {
        return null
    }
    if (data === null || data === undefined)
        return null
    var records = Object.prototype.toString.call(data) === "[object Array]" ? data : [data]
    var out = []
    for (var i = 0; i < records.length; ++i) {
        var d = records[i]
        if (!d)
            continue
        var title = String(d.trackName || d.name || "")
        var artist = String(d.artistName || "")
        if (!title && !artist)
            continue
        var synced = String(d.syncedLyrics || "")
        var plain = String(d.plainLyrics || "")
        var lf = String(d.lyricsfile || "")
        var quality = "plain"
        if (isWordSyncedRecord(d, synced) && (lf || synced))
            quality = "word"
        else if (synced.trim().length > 0)
            quality = "line"
        else if (plain.trim().length === 0)
            continue
        out.push({
            provider: "lrclib",
            id: d.id !== undefined ? d.id : 0,
            title: title,
            artist: artist,
            album: String(d.albumName || ""),
            duration: Number(d.duration) > 0 ? Number(d.duration) : 0,
            instrumental: d.instrumental === true,
            syncedLyrics: synced,
            plainLyrics: plain,
            lyricsfile: lf,
            hasWordSync: d.hasWordSync === true,
            quality: quality,
            sourceUrl: d.id !== undefined
                    ? "https://lrclib.net/api/get/" + String(d.id)
                    : "https://lrclib.net/"
        })
    }
    return out
}

// ---------------------------------------------------------------------------
// Megalobiz (офіційний публічний API v1)
// ---------------------------------------------------------------------------
function megalobizSearchUrl(meta) {
    var parts = []
    if (meta.q) {
        parts.push("q=" + enc(meta.q))
    } else if (meta.title && meta.artist) {
        parts.push("title=" + enc(meta.title))
        parts.push("artist=" + enc(meta.artist))
    } else {
        parts.push("q=" + enc(meta.title || meta.artist || ""))
    }
    var dur = Number(meta.duration)
    if (isFinite(dur) && dur > 0 && dur <= 3600)
        parts.push("duration=" + String(Math.round(dur)))
    parts.push("limit=8")
    return "https://api.megalobiz.com/api/public/v1/search?" + parts.join("&")
}

function megalobizLrcUrl(candidate) {
    if (candidate && candidate.lrcUrl)
        return String(candidate.lrcUrl)
    if (candidate && candidate.id)
        return "https://api.megalobiz.com/api/public/v1/lrc/" + String(candidate.id) + "?format=lrc"
    return ""
}

function parseMegalobizSearch(body) {
    var data = null
    try {
        data = JSON.parse(String(body || ""))
    } catch (e) {
        return null
    }
    if (!data || !data.results || data.results.length === undefined)
        return []
    var out = []
    for (var i = 0; i < data.results.length; ++i) {
        var r = data.results[i]
        if (!r || r.id === undefined)
            continue
        out.push({
            provider: "megalobiz",
            id: r.id,
            title: String(r.title || ""),
            artist: String(r.artist || ""),
            album: "",
            duration: Number(r.duration) > 0 ? Number(r.duration) : 0,
            serverScore: Number(r.score) || 0,
            sourceUrl: String(r.url || ("https://megalobiz.com/lrc/" + String(r.id))),
            lrcUrl: String(r.lrc_url || megalobizLrcUrl(r)),
            quality: "line",
            instrumental: false
        })
    }
    return out
}

function parseMegalobizLrc(body, candidate) {
    var text = String(body || "")
    var trimmed = text.trim()
    if (trimmed.length === 0)
        return null
    // Захист від HTML-сторінки помилки чи JSON замість LRC.
    if (trimmed.charAt(0) === "<" || trimmed.charAt(0) === "{")
        return null
    var c = candidate || {}
    return {
        provider: "megalobiz",
        id: c.id !== undefined ? c.id : 0,
        title: String(c.title || c.candidateTitle || ""),
        artist: String(c.artist || c.candidateArtist || ""),
        album: "",
        duration: Number(c.duration) > 0 ? Number(c.duration) : 0,
        raw: text,
        format: "lrc",
        quality: /\d{1,3}:\d{1,2}/.test(text) ? "line" : "plain",
        sourceUrl: String(c.sourceUrl || ""),
        matchScore: Number(c.matchScore) || 0
    }
}

// ---------------------------------------------------------------------------
// lyrics.ovh
// ---------------------------------------------------------------------------
function lyricsOvhUrl(meta) {
    return "https://api.lyrics.ovh/v1/" + enc(meta.artist) + "/" + enc(meta.title)
}

function parseLyricsOvh(body) {
    var data = null
    try {
        data = JSON.parse(String(body || ""))
    } catch (e) {
        return null
    }
    var text = data ? String(data.lyrics || "") : ""
    if (text.trim().length === 0)
        return null
    return {
        provider: "lyrics.ovh",
        title: "",
        artist: "",
        album: "",
        duration: 0,
        raw: text,
        format: "plain",
        quality: "plain",
        instrumental: false
    }
}

// ---------------------------------------------------------------------------
// Локальні вбудовані теги (ffprobe -show_entries format_tags)
// ---------------------------------------------------------------------------
function parseFfprobeLyricsTags(body) {
    var data = null
    try {
        data = JSON.parse(String(body || ""))
    } catch (e) {
        return ""
    }
    if (!data || !data.format || !data.format.tags)
        return ""
    var tags = data.format.tags
    for (var key in tags) {
        if (!Object.prototype.hasOwnProperty.call(tags, key))
            continue
        var k = String(key).toLowerCase()
        if (k === "lyrics" || k === "unsyncedlyrics" || k === "syncedlyrics"
                || k === "lrc" || k.indexOf("lyrics") === 0 || k.indexOf("lyric") === 0) {
            var value = tags[key]
            if (value !== undefined && value !== null && String(value).trim().length > 0)
                return String(value)
        }
    }
    return ""
}

function parseRetryAfter(value) {
    var s = String(value === undefined || value === null ? "" : value).trim()
    if (!s)
        return 0
    var seconds = Number(s)
    if (isFinite(seconds) && seconds >= 0)
        return Math.min(3600, Math.max(0, Math.ceil(seconds)))
    var when = Date.parse(s)
    if (isFinite(when)) {
        var diff = Math.ceil((when - Date.now()) / 1000)
        return Math.min(3600, Math.max(0, diff))
    }
    return 0
}
