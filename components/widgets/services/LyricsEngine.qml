import QtQuick
import "lyrics/LyricsMatcher.js" as LyricsMatcher
import "lyrics/LyricsProviders.js" as LyricsProviders

// ============================================================================
// LyricsEngine — послідовний Multi-Source Lyrics Engine.
//
// Отримує метадані треку, виконує послідовний fallback:
//   LRCLIB (get exact → get без альбому/тривалості → search clean/base)
//   → Megalobiz (офіційний API: search → lrc)
//   → lyrics.ovh (plain).
//
// Пріоритет якості: word-synced / line-synced одразу завершують пошук;
// plain від LRCLIB зберігається як fallback і поступається синхронізованому
// результату Megalobiz, але не витрачає запит на lyrics.ovh.
//
// Одночасно виконується лише один HTTP-запит. Підтримуються timeout, 429 +
// Retry-After, інтервал між запитами (Megalobiz — 2 с, ≤30/хв), незалежне
// вимкнення провайдерів, скасування при зміні треку.
// ============================================================================
QtObject {
    id: root

    property bool lrclibEnabled: true
    property bool megalobizEnabled: true
    property bool lyricsOvhEnabled: true
    property int requestSpacingMs: 200
    // Megalobiz без ключа: 30 запитів/хв на IP → не частіше одного разу на 2 с.
    property int megalobizSpacingMs: 2000
    property int requestTimeoutMs: 8000

    property bool busy: false
    property string lastError: ""
    property int lastCooldownSeconds: 0
    property var providerCooldownUntil: ({})
    property var lastMeta: null

    property var request: null
    property var _queue: []
    property var _meta: null
    property var _pendingPlain: null
    property var _pendingTask: null
    property var _lastRequestAt: ({})
    property bool _sawNotFound: false
    property bool _sawError: false
    property string _errorReason: ""
    property int _generation: 0
    property bool _hadRequest: false

    signal resolved(var result)
    signal failed(string reason)

    property Timer spacingTimer: Timer {
        id: spacingTimer
        interval: Math.max(0, root.requestSpacingMs)
        repeat: false
        onTriggered: {
            if (!root.busy)
                return
            if (root._pendingTask) {
                var task = root._pendingTask
                root._pendingTask = null
                if (root.providerEnabled(task.provider))
                    root._startTask(task)
                else
                    root._next()
                return
            }
            root._next()
        }
    }

    function _providerWait(provider) {
        var spacing = provider === "megalobiz" ? root.megalobizSpacingMs : 0
        if (spacing <= 0)
            return 0
        var last = Number(root._lastRequestAt[provider] || 0)
        if (last <= 0)
            return 0
        var elapsed = Date.now() - last
        return elapsed >= spacing ? 0 : spacing - elapsed
    }

    function providerEnabled(id) {
        if (id === "lrclib")
            return root.lrclibEnabled
        if (id === "megalobiz")
            return root.megalobizEnabled
        if (id === "lyrics.ovh")
            return root.lyricsOvhEnabled
        return false
    }

    function abort() {
        root._generation++
        if (root.request) {
            try {
                root.request.abort()
            } catch (e) {}
            root.request = null
        }
        spacingTimer.stop()
        root._queue = []
        root._pendingPlain = null
        root._pendingTask = null
        root._hadRequest = false
        root.busy = false
    }

    function lookup(meta) {
        root.abort()
        root.lastError = ""
        root.lastCooldownSeconds = 0
        root._sawNotFound = false
        root._sawError = false
        root._errorReason = ""
        root._pendingPlain = null
        root._meta = {
            title: String(meta && meta.title !== undefined && meta.title !== null ? meta.title : "").trim(),
            artist: String(meta && meta.artist !== undefined && meta.artist !== null ? meta.artist : "").trim(),
            album: String(meta && meta.album !== undefined && meta.album !== null ? meta.album : "").trim(),
            duration: Number(meta && meta.duration ? meta.duration : 0)
        }
        root.lastMeta = root._meta
        root._queue = root.buildQueue(root._meta)
        root.busy = true
        root._next()
    }

    function buildQueue(meta) {
        var q = []
        var plan = LyricsMatcher.queryPlan(meta)
        var cleanMeta = {
            title: plan.cleanTitle,
            artist: plan.mainArtist,
            album: LyricsMatcher.cleanTitle(meta.album),
            duration: meta.duration
        }
        var baseMeta = {
            title: plan.baseTitle,
            artist: plan.mainArtist,
            album: cleanMeta.album,
            duration: meta.duration
        }

        if (root.lrclibEnabled && cleanMeta.title.length > 0 && cleanMeta.artist.length > 0) {
            if (cleanMeta.album.length > 0 || cleanMeta.duration > 0) {
                q.push({
                    provider: "lrclib",
                    kind: "lrclib_get_detailed",
                    url: LyricsProviders.lrclibGetUrl(cleanMeta, true),
                    timeout: 6000
                })
            }
            q.push({
                provider: "lrclib",
                kind: "lrclib_get_simple",
                url: LyricsProviders.lrclibGetUrl(cleanMeta, false),
                timeout: 6000
            })
            q.push({
                provider: "lrclib",
                kind: "lrclib_search",
                url: LyricsProviders.lrclibSearchUrl(cleanMeta),
                timeout: 6000
            })
            if (baseMeta.title !== cleanMeta.title && baseMeta.title.length > 0) {
                q.push({
                    provider: "lrclib",
                    kind: "lrclib_search",
                    url: LyricsProviders.lrclibSearchUrl(baseMeta),
                    timeout: 6000
                })
            }
        }

        if (root.megalobizEnabled && (plan.baseTitle.length > 0 || plan.mainArtist.length > 0)) {
            // Частина архівів Megalobiz збережена як "Artist - Title" без
            // заповненого поля artist; структурований пошук їх не знаходить,
            // тому запасний вільний q-пошук ставиться в чергу лише за
            // відсутності прийнятного результату (і без уже знайденого plain).
            var qUrl = ""
            if (plan.mainArtist.length > 0 && plan.cleanTitle.length > 0) {
                qUrl = LyricsProviders.megalobizSearchUrl({
                    q: plan.cleanTitle + " " + plan.mainArtist,
                    duration: meta.duration
                })
            }
            q.push({
                provider: "megalobiz",
                kind: "mega_search",
                variant: "structured",
                qUrl: qUrl,
                url: LyricsProviders.megalobizSearchUrl({
                    title: plan.baseTitle,
                    artist: plan.mainArtist,
                    duration: meta.duration
                }),
                timeout: 6000
            })
        }

        if (root.lyricsOvhEnabled && plan.cleanTitle.length > 0 && plan.mainArtist.length > 0) {
            q.push({
                provider: "lyrics.ovh",
                kind: "ovh_get",
                url: LyricsProviders.lyricsOvhUrl({
                    title: plan.cleanTitle,
                    artist: plan.mainArtist
                }),
                lookupTitle: plan.cleanTitle,
                lookupArtist: plan.mainArtist,
                timeout: root.requestTimeoutMs
            })
        }

        return q
    }

    function _next() {
        if (!root.busy)
            return
        while (root._queue.length > 0) {
            var peek = root._queue[0]
            if (peek.provider === "lyrics.ovh" && root._pendingPlain) {
                root._resolve(root._pendingPlain)
                return
            }
            var task = root._queue.shift()
            if (!root.providerEnabled(task.provider))
                continue
            var until = Number(root.providerCooldownUntil[task.provider] || 0)
            if (until > Date.now()) {
                root._sawError = true
                root._errorReason = "rate_limited"
                root.lastError = "rate_limited"
                continue
            }
            var wait = root._providerWait(task.provider)
            if (wait > 0) {
                root._pendingTask = task
                spacingTimer.interval = Math.max(1, Math.ceil(wait))
                spacingTimer.restart()
                return
            }
            root._startTask(task)
            return
        }
        if (root._pendingPlain) {
            root._resolve(root._pendingPlain)
            return
        }
        root.busy = false
        var reason = "not_found"
        if (root._sawError && !root._sawNotFound)
            reason = root._errorReason || "provider_error"
        root.failed(reason)
    }

    function _scheduleNext() {
        if (!root.busy)
            return
        if (root.requestSpacingMs > 0 && root._hadRequest) {
            spacingTimer.interval = Math.max(0, root.requestSpacingMs)
            spacingTimer.restart()
        } else {
            root._next()
        }
    }

    function _startTask(task) {
        var generation = root._generation
        var xhr = new XMLHttpRequest()
        root.request = xhr
        try {
            xhr.open("GET", task.url, true)
        } catch (e) {
            root.request = null
            root._sawError = true
            root._errorReason = "network"
            root.lastError = "open_failed"
            root._scheduleNext()
            return
        }
        xhr.timeout = Number(task.timeout) > 0 ? Number(task.timeout) : root.requestTimeoutMs
        var headers = LyricsProviders.headersFor(task.provider)
        for (var h in headers) {
            if (Object.prototype.hasOwnProperty.call(headers, h)) {
                try {
                    xhr.setRequestHeader(h, headers[h])
                } catch (e) {}
            }
        }

        function currentRequest() {
            return root.busy && root.request === xhr && generation === root._generation
        }

        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (!currentRequest())
                return
            root.request = null
            root._onResponse(task, xhr.status, xhr.responseText, xhr)
        }
        xhr.ontimeout = function() {
            if (!currentRequest())
                return
            root.request = null
            root._sawError = true
            root._errorReason = "timeout"
            root.lastError = "timeout"
            root._scheduleNext()
        }
        xhr.onerror = function() {
            if (!currentRequest())
                return
            root.request = null
            root._sawError = true
            root._errorReason = "network"
            root.lastError = "network"
            root._scheduleNext()
        }
        root._hadRequest = true
        var lastMap = {}
        var existingLast = root._lastRequestAt || ({})
        for (var lk in existingLast) {
            if (Object.prototype.hasOwnProperty.call(existingLast, lk))
                lastMap[lk] = existingLast[lk]
        }
        lastMap[task.provider] = Date.now()
        root._lastRequestAt = lastMap
        try {
            xhr.send()
        } catch (e) {
            if (root.request === xhr) {
                root.request = null
                root._sawError = true
                root._errorReason = "network"
                root.lastError = "send_failed"
                root._scheduleNext()
            }
        }
    }

    function _setCooldown(provider, seconds) {
        var delay = Number(seconds)
        if (!isFinite(delay) || delay <= 0)
            delay = 60
        delay = Math.min(3600, Math.max(1, delay))
        root.lastCooldownSeconds = delay
        var next = {}
        var existing = root.providerCooldownUntil || ({})
        for (var k in existing) {
            if (Object.prototype.hasOwnProperty.call(existing, k))
                next[k] = existing[k]
        }
        next[provider] = Date.now() + delay * 1000
        root.providerCooldownUntil = next
    }

    function _onResponse(task, status, body, xhr) {
        var provider = task.provider
        if (status === 429) {
            var retryAfter = 0
            try {
                retryAfter = LyricsProviders.parseRetryAfter(xhr.getResponseHeader("Retry-After"))
            } catch (e) {}
            root._setCooldown(provider, retryAfter > 0 ? retryAfter : 60)
            root._sawError = true
            root._errorReason = "rate_limited"
            root.lastError = "rate_limited"
            root._scheduleNext()
            return
        }
        if (status === 404 || status === 400 || status === 204) {
            root._sawNotFound = true
            root._maybeQueueMegaQ(task)
            root._scheduleNext()
            return
        }
        if (status < 200 || status >= 300) {
            root._sawError = true
            root._errorReason = status === 0 ? "network" : "provider_error"
            root.lastError = "http_" + String(status)
            root._scheduleNext()
            return
        }

        if (task.kind === "lrclib_get_detailed" || task.kind === "lrclib_get_simple"
                || task.kind === "lrclib_search") {
            root._handleLrclib(body)
            return
        }
        if (task.kind === "mega_search") {
            root._handleMegalobizSearch(body, task)
            return
        }
        if (task.kind === "mega_lrc") {
            root._handleMegalobizLrc(body, task)
            return
        }
        if (task.kind === "ovh_get") {
            root._handleLyricsOvh(body, task)
            return
        }
        root._scheduleNext()
    }

    function _handleLrclib(body) {
        var candidates = LyricsProviders.parseLrclibJson(body)
        if (candidates === null) {
            root._sawError = true
            root._errorReason = "provider_error"
            root.lastError = "invalid_response"
            root._scheduleNext()
            return
        }
        if (candidates.length === 0) {
            root._sawNotFound = true
            root._scheduleNext()
            return
        }
        var best = LyricsMatcher.selectBest(root._meta, candidates)
        if (!best) {
            root._sawNotFound = true
            root._scheduleNext()
            return
        }
        if (best.quality === "plain") {
            if (!root._pendingPlain || best.matchScore > root._pendingPlain.matchScore)
                root._pendingPlain = best
            root._scheduleNext()
            return
        }
        root._resolve(best)
    }

    function _maybeQueueMegaQ(task) {
        if (!task || task.variant !== "structured" || !task.qUrl)
            return false
        if (root._pendingPlain)
            return false
        for (var i = 0; i < root._queue.length; ++i) {
            if (root._queue[i] && root._queue[i].kind === "mega_search"
                    && root._queue[i].variant === "q")
                return false
        }
        root._queue.unshift({
            provider: "megalobiz",
            kind: "mega_search",
            variant: "q",
            url: task.qUrl,
            timeout: 6000
        })
        return true
    }

    function _handleMegalobizSearch(body, task) {
        var candidates = LyricsProviders.parseMegalobizSearch(body)
        if (candidates === null) {
            root._sawError = true
            root._errorReason = "provider_error"
            root.lastError = "invalid_response"
            root._scheduleNext()
            return
        }
        if (candidates.length === 0) {
            root._sawNotFound = true
            root._maybeQueueMegaQ(task)
            root._scheduleNext()
            return
        }
        var best = LyricsMatcher.selectBest(root._meta, candidates)
        if (!best) {
            root._sawNotFound = true
            root._maybeQueueMegaQ(task)
            root._scheduleNext()
            return
        }
        root._queue.unshift({
            provider: "megalobiz",
            kind: "mega_lrc",
            variant: task.variant,
            qUrl: task.qUrl,
            url: LyricsProviders.megalobizLrcUrl(best),
            candidate: best,
            timeout: 6000
        })
        root._scheduleNext()
    }

    function _handleMegalobizLrc(body, task) {
        var cand = LyricsProviders.parseMegalobizLrc(body, task.candidate)
        if (!cand) {
            root._sawNotFound = true
            root._maybeQueueMegaQ(task)
            root._scheduleNext()
            return
        }
        if (root._pendingPlain) {
            if (cand.quality !== "plain") {
                cand.matchScore = Number(task.candidate.matchScore) || 0
                cand.match = task.candidate.match || null
                root._resolve(cand)
            } else {
                var pending = root._pendingPlain
                cand.matchScore = Number(task.candidate.matchScore) || 0
                if (pending.matchScore >= cand.matchScore)
                    root._resolve(pending)
                else
                    root._resolve(cand)
            }
            return
        }
        cand.matchScore = Number(task.candidate.matchScore) || 0
        cand.match = task.candidate.match || null
        root._resolve(cand)
    }

    function _handleLyricsOvh(body, task) {
        var cand = LyricsProviders.parseLyricsOvh(body)
        if (!cand) {
            root._sawNotFound = true
            root._scheduleNext()
            return
        }
        if (root._pendingPlain) {
            root._resolve(root._pendingPlain)
            return
        }
        cand.sourceUrl = task.url
        cand.title = task.lookupTitle || (root._meta ? root._meta.title : "")
        cand.artist = task.lookupArtist || (root._meta ? root._meta.artist : "")
        cand.candidateTitle = cand.title
        cand.candidateArtist = cand.artist
        cand.matchScore = 0.78
        cand.match = { score: 0.78, quality: "plain", accepted: true,
                       candidateTitle: cand.title, candidateArtist: cand.artist }
        root._resolve(cand)
    }

    function _resolve(cand) {
        if (!root.busy)
            return
        if (cand) {
            var m = cand.match || null
            if (!cand.candidateTitle)
                cand.candidateTitle = (m && m.candidateTitle) || cand.title || ""
            if (!cand.candidateArtist)
                cand.candidateArtist = (m && m.candidateArtist) || cand.artist || ""
        }
        spacingTimer.stop()
        root._queue = []
        root._pendingPlain = null
        root._pendingTask = null
        root.busy = false
        root.resolved(cand)
    }
}
