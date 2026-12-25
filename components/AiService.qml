pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// AiService — мультипровайдерний ІІ-чат для бічної панелі (вкладка Intelligence).
//
// Провайдери: openrouter · gemini · local (LM Studio / Ollama) · custom
// (будь-який OpenAI-сумісний: DeepSeek, Groq, xAI, ...).
//
// Безпека ключів:
//   • API-ключі зберігаються ТІЛЬКИ в ai_secrets.json (chmod 600), а не в
//     settings.json (там лише несекретні параметри: провайдер, модель, ...).
//   • Запити до чату виконує `curl --config <(...)`: заголовки (з ключем) і
//     JSON-тіло передаються через stdin, тому ключ НІКОЛИ не потрапляє в
//     `ps aux` / argv, а екранування спецсимволів не залежить від shell.
//   • Список моделей завантажується через XMLHttpRequest (ключ лише в пам'яті).
// ============================================================================
QtObject {
    id: root

    readonly property string secretsPath: Quickshell.shellDir + "/ai_secrets.json"

    // ---------------- Несекретні налаштування (settings.json → Ai.*) ----------------
    readonly property var cfg: (Config.settings && Config.settings.Ai) ? Config.settings.Ai : ({})
    readonly property string provider: {
        var p = String(cfg.provider || "openrouter")
        return ["openrouter", "gemini", "local", "custom"].indexOf(p) >= 0 ? p : "openrouter"
    }
    readonly property real temperature: cfg.temperature !== undefined ? Number(cfg.temperature) : 0.5
    readonly property string systemPrompt: String(cfg.systemPrompt || "")
    readonly property string localBaseUrl: String(cfg.localBaseUrl || "http://127.0.0.1:1234/v1")
    readonly property var customProviders: Array.isArray(cfg.customProviders) ? cfg.customProviders : []
    readonly property string customActive: String(cfg.customActive || "")
    readonly property var favorites: Array.isArray(cfg.favorites) ? cfg.favorites : []
    readonly property var modelMap: (cfg.models && typeof cfg.models === "object") ? cfg.models : ({})

    readonly property string providerKey: root.provider === "custom"
        ? "custom:" + root.customActive : root.provider
    readonly property string model: String(root.modelMap[root.providerKey] || "")
    readonly property var activeCustom: {
        for (var i = 0; i < root.customProviders.length; ++i)
            if (root.customProviders[i].id === root.customActive)
                return root.customProviders[i]
        return null
    }
    readonly property string providerTitle: {
        if (root.provider === "openrouter") return "OpenRouter"
        if (root.provider === "gemini") return "Gemini"
        if (root.provider === "local") return "Local"
        return root.activeCustom ? String(root.activeCustom.name) : "Custom"
    }

    // ---------------- Секрети (ai_secrets.json, chmod 600) ----------------
    property var secrets: ({})
    function apiKeyFor(key) { return String(root.secrets[key] || "") }
    readonly property bool hasKey: root.apiKeyFor(root.providerKey) !== ""
    readonly property bool needsKey: root.provider === "openrouter" || root.provider === "gemini"

    function setApiKey(key, value) {
        var copy = JSON.parse(JSON.stringify(root.secrets))
        var v = String(value || "").trim()
        if (v === "")
            delete copy[key]
        else
            copy[key] = v
        root.secrets = copy
        root._writeSecrets()
    }

    property bool _writeQueued: false
    function _writeSecrets() {
        if (writeProc.running) {
            root._writeQueued = true
            return
        }
        writeProc.payload = JSON.stringify(root.secrets)
        writeProc.running = true
    }

    property Process readProc: Process {
        command: ["sh", "-c", "if [ -f \"$1\" ]; then cat \"$1\"; else echo '{}'; fi", "sh", root.secretsPath]
        stdout: StdioCollector { id: readOut; waitForEnd: true }
        onExited: {
            try {
                var parsed = JSON.parse(String(readOut.text || "{}"))
                if (parsed && typeof parsed === "object")
                    root.secrets = parsed
            } catch (e) {
                root.secrets = ({})
            }
        }
    }

    property Process writeProc: Process {
        property string payload: ""
        stdinEnabled: true
        // umask 077 + chmod 600: файл ключів доступний лише власнику.
        command: ["sh", "-c",
            "umask 077; IFS= read -r l; printf '%s\\n' \"$l\" > \"$1.tmp\" && chmod 600 \"$1.tmp\" && mv -f \"$1.tmp\" \"$1\"",
            "sh", root.secretsPath]
        onStarted: write(writeProc.payload + "\n")
        onExited: {
            writeProc.payload = ""
            if (root._writeQueued) {
                root._writeQueued = false
                root._writeSecrets()
            }
        }
    }

    // ---------------- Налаштування: сеттери ----------------
    function setProvider(p) {
        Config.setProp("Ai.provider", String(p))
        root.fetchModels(root.providerKey, false)
    }
    function setModel(id) {
        var copy = JSON.parse(JSON.stringify(root.modelMap))
        copy[root.providerKey] = String(id)
        Config.setProp("Ai.models", copy)
    }
    function setTemperature(t) {
        var v = Math.max(0, Math.min(2, Math.round(Number(t) * 10) / 10))
        if (!isNaN(v))
            Config.setProp("Ai.temperature", v)
    }
    function setSystemPrompt(text) { Config.setProp("Ai.systemPrompt", String(text || "")) }
    function setLocalBaseUrl(url) {
        Config.setProp("Ai.localBaseUrl", String(url || "").trim())
        root.fetchModels("local", true)
    }
    function addCustomProvider(name, baseUrl) {
        var n = String(name || "").trim()
        var u = String(baseUrl || "").trim()
        if (n === "" || u === "")
            return ""
        var id = "c" + Date.now().toString(36)
        var list = JSON.parse(JSON.stringify(root.customProviders))
        list.push({ id: id, name: n, baseUrl: u })
        Config.setProp("Ai.customProviders", list)
        Config.setProp("Ai.customActive", id)
        Config.setProp("Ai.provider", "custom")
        return id
    }
    function selectCustom(id) {
        Config.setProp("Ai.customActive", String(id))
        Config.setProp("Ai.provider", "custom")
        root.fetchModels("custom:" + id, false)
    }
    function removeCustom(id) {
        var list = []
        for (var i = 0; i < root.customProviders.length; ++i)
            if (root.customProviders[i].id !== id)
                list.push(root.customProviders[i])
        Config.setProp("Ai.customProviders", list)
        root.setApiKey("custom:" + id, "")
        Config.setProp("Ai.customActive", list.length > 0 ? list[0].id : "")
    }
    function updateCustomUrl(id, url) {
        var list = JSON.parse(JSON.stringify(root.customProviders))
        for (var i = 0; i < list.length; ++i)
            if (list[i].id === id)
                list[i].baseUrl = String(url || "").trim()
        Config.setProp("Ai.customProviders", list)
    }
    function isFavorite(key, id) { return root.favorites.indexOf(key + "|" + id) >= 0 }
    function toggleFavorite(key, id) {
        var entry = key + "|" + id
        var list = root.favorites.slice()
        var i = list.indexOf(entry)
        if (i >= 0) list.splice(i, 1); else list.push(entry)
        Config.setProp("Ai.favorites", list)
    }

    function baseUrlFor(key) {
        if (key === "openrouter") return "https://openrouter.ai/api/v1"
        if (key === "gemini") return "https://generativelanguage.googleapis.com/v1beta"
        if (key === "local") return root.localBaseUrl.replace(/\/+$/, "")
        if (String(key).indexOf("custom:") === 0) {
            var id = String(key).slice(7)
            for (var i = 0; i < root.customProviders.length; ++i)
                if (root.customProviders[i].id === id)
                    return String(root.customProviders[i].baseUrl || "").replace(/\/+$/, "")
        }
        return ""
    }

    // ---------------- Список моделей (кеш на сесію) ----------------
    property var modelLists: ({})
    property bool modelsLoading: false
    property string modelsError: ""
    property string modelsLoadingKey: ""

    function modelsFor(key) { return root.modelLists[key] || [] }

    function fetchModels(key, force) {
        key = String(key || root.providerKey)
        if (key === "custom:" || key === "")
            return
        if (force !== true && root.modelsFor(key).length > 0)
            return
        var base = root.baseUrlFor(key)
        if (base === "") {
            root.modelsError = I18n.t("sidepanel.ai.err_no_base_url")
            return
        }
        var url = key === "openrouter" ? base + "/models"
                : key === "gemini" ? base + "/models?pageSize=200"
                : base + "/models"
        var apiKey = root.apiKeyFor(key)
        if (key === "gemini" && apiKey === "") {
            root.modelsError = I18n.t("sidepanel.ai.err_key_for_gemini")
            return
        }

        root.modelsLoading = true
        root.modelsLoadingKey = key
        root.modelsError = ""

        var reqHeaders = ({})
        if (key === "gemini")
            reqHeaders["x-goog-api-key"] = apiKey
        else if (apiKey !== "")
            reqHeaders["Authorization"] = "Bearer " + apiKey
        if (key === "openrouter") {
            reqHeaders["HTTP-Referer"] = "https://github.com/un11on/QuickShellUA"
            reqHeaders["X-Title"] = "QuickShellUA"
        }

        function fail(msg) {
            root.modelsLoading = false
            root.modelsError = msg
        }
        HttpClient.request({
            method: "GET",
            url: url,
            headers: reqHeaders,
            timeout: 15
        }, function(res) {
            if (res.timeout) {
                fail(I18n.t("sidepanel.ai.err_timeout"))
                return
            }
            if (!res.ok) {
                if (res.status > 0)
                    fail(I18n.t("sidepanel.ai.err_http", { status: res.status }))
                else
                    fail(I18n.t("sidepanel.ai.err_network"))
                return
            }
            try {
                var json = JSON.parse(res.body)
                var out = []
                if (key === "gemini") {
                    var gm = json.models || []
                    for (var i = 0; i < gm.length; ++i) {
                        var m = gm[i]
                        var methods = m.supportedGenerationMethods || []
                        if (methods.indexOf("generateContent") < 0)
                            continue
                        out.push({
                            id: String(m.name || "").replace(/^models\//, ""),
                            name: String(m.displayName || m.name || ""),
                            context: Number(m.inputTokenLimit || 0),
                            free: false
                        })
                    }
                } else {
                    var data = json.data || json.models || []
                    for (var j = 0; j < data.length; ++j) {
                        var d = data[j]
                        var id = String(d.id || d.name || "")
                        if (id === "")
                            continue
                        var pr = d.pricing
                        var free = id.slice(-5) === ":free"
                            || (pr && String(pr.prompt) === "0" && String(pr.completion) === "0")
                        out.push({
                            id: id,
                            name: String(d.name || id),
                            context: Number(d.context_length || 0),
                            free: key === "openrouter" ? free === true : false
                        })
                    }
                }
                out.sort(function(a, b) { return a.name.localeCompare(b.name) })
                var copy = JSON.parse(JSON.stringify(root.modelLists))
                copy[key] = out
                root.modelLists = copy
                root.modelsLoading = false
                root.modelsError = out.length === 0 ? I18n.t("sidepanel.ai.err_no_models") : ""
                if (key === root.providerKey && root.model === "" && out.length > 0
                        && (key === "local" || key.indexOf("custom:") === 0))
                    root.setModel(out[0].id)
            } catch (e) {
                fail(I18n.t("sidepanel.ai.err_parse"))
            }
        })
    }

    // ---------------- Чат ----------------
    property ListModel messages: ListModel {}
    property bool streaming: false
    property int sessionTokens: 0
    property string statusKey: ""
    signal openModelPicker()
    signal openKeySettings()

    property int _assistantIndex: -1
    property string _assistantBuf: ""
    property int _httpStatus: 0
    property string _rawBody: ""
    property string _errBuf: ""
    property string _streamError: ""
    property int _usageTotal: 0
    property bool _stopped: false
    property int _promptChars: 0
    property string _pendingConfig: ""

    function _estimate(chars) { return Math.ceil(chars / 4) }

    function _appendMessage(role, content, isError, errorKind, streaming) {
        root.messages.append({
            role: role,
            content: content,
            isError: isError === true,
            errorKind: errorKind || "",
            streaming: streaming === true
        })
        return root.messages.count - 1
    }

    function info(text) { root._appendMessage("info", text, false, "", false) }

    function clearChat() {
        root.stop()
        root.messages.clear()
        root.sessionTokens = 0
    }

    function _handleCommand(text) {
        var parts = text.trim().split(/\s+/)
        var cmd = parts[0].toLowerCase()
        var rest = text.trim().slice(parts[0].length).trim()
        if (cmd === "/clear") {
            root.clearChat()
        } else if (cmd === "/temp") {
            var t = parseFloat(rest)
            if (isNaN(t) || t < 0 || t > 2) {
                root.info(I18n.t("sidepanel.ai.cmd_temp_usage"))
            } else {
                root.setTemperature(t)
                root.info(I18n.t("sidepanel.ai.cmd_temp_set", { value: Math.round(t * 10) / 10 }))
            }
        } else if (cmd === "/system") {
            root.setSystemPrompt(rest)
            root.info(rest === "" ? I18n.t("sidepanel.ai.cmd_system_cleared")
                                  : I18n.t("sidepanel.ai.cmd_system_set"))
        } else if (cmd === "/model") {
            root.openModelPicker()
        } else {
            root.info(I18n.t("sidepanel.ai.cmd_unknown"))
        }
    }

    function submit(text) {
        var t = String(text || "").trim()
        if (t === "" || root.streaming)
            return
        if (t.charAt(0) === "/") {
            root._handleCommand(t)
            return
        }
        if (root.needsKey && !root.hasKey) {
            root._appendMessage("assistant", I18n.t("sidepanel.ai.err_need_key", { provider: root.providerTitle }),
                                true, "nokey", false)
            return
        }
        if (root.model === "") {
            root._appendMessage("assistant", I18n.t("sidepanel.ai.err_need_model"), true, "nomodel", false)
            return
        }
        if (root.baseUrlFor(root.providerKey) === "") {
            root._appendMessage("assistant", I18n.t("sidepanel.ai.err_no_base_url"), true, "nokey", false)
            return
        }

        root._appendMessage("user", t, false, "", false)
        root._send()
    }

    function _historyForRequest() {
        var out = []
        for (var i = 0; i < root.messages.count; ++i) {
            var m = root.messages.get(i)
            if ((m.role === "user" || m.role === "assistant") && !m.isError && m.content !== "")
                out.push({ role: m.role, content: String(m.content) })
        }
        return out
    }

    function _q(s) {
        return "\"" + String(s).replace(/[\r\n]/g, "").replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\""
    }

    function _send() {
        var key = root.providerKey
        var apiKey = root.apiKeyFor(key)
        var hist = root._historyForRequest()
        var url = ""
        var headers = ["Content-Type: application/json"]
        var body

        var chars = root.systemPrompt.length
        for (var h = 0; h < hist.length; ++h)
            chars += hist[h].content.length
        root._promptChars = chars

        if (key === "gemini") {
            url = root.baseUrlFor("gemini") + "/models/" + encodeURIComponent(root.model)
                + ":streamGenerateContent?alt=sse"
            headers.push("x-goog-api-key: " + apiKey)
            var contents = []
            for (var i = 0; i < hist.length; ++i)
                contents.push({ role: hist[i].role === "assistant" ? "model" : "user",
                                parts: [{ text: hist[i].content }] })
            body = { contents: contents, generationConfig: { temperature: root.temperature } }
            if (root.systemPrompt !== "")
                body.systemInstruction = { parts: [{ text: root.systemPrompt }] }
        } else {
            url = root.baseUrlFor(key) + "/chat/completions"
            if (apiKey !== "")
                headers.push("Authorization: Bearer " + apiKey)
            if (key === "openrouter") {
                headers.push("HTTP-Referer: https://github.com/un11on/QuickShellUA")
                headers.push("X-Title: QuickShellUA")
            }
            var msgs = []
            if (root.systemPrompt !== "")
                msgs.push({ role: "system", content: root.systemPrompt })
            for (var j = 0; j < hist.length; ++j)
                msgs.push(hist[j])
            body = { model: root.model, messages: msgs, stream: true, temperature: root.temperature }
            if (key === "openrouter" || key === "local")
                body.stream_options = { include_usage: true }
        }

        // JSON-конфіг через stdin у `qsua http sse`: ключ не потрапляє в argv/ps.
        var headerMap = ({})
        for (var k = 0; k < headers.length; ++k) {
            var sep = headers[k].indexOf(":")
            if (sep > 0)
                headerMap[headers[k].slice(0, sep).trim()] = headers[k].slice(sep + 1).trim()
        }
        root._pendingConfig = JSON.stringify({
            method: "POST",
            url: url,
            headers: headerMap,
            body: JSON.stringify(body),
            timeout: 900,
            connectTimeout: 15
        }) + "\n"

        root._assistantBuf = ""
        root._httpStatus = 0
        root._rawBody = ""
        root._errBuf = ""
        root._streamError = ""
        root._usageTotal = 0
        root._stopped = false
        root._assistantIndex = root._appendMessage("assistant", "", false, "", true)
        root.streaming = true
        if (chatProc.running)
            chatProc.running = false
        chatProc.running = true
    }

    function stop() {
        if (!root.streaming)
            return
        root._stopped = true
        chatProc.running = false
    }

    function _extractRawDetail(raw) {
        if (raw === undefined || raw === null)
            return ""
        var s = typeof raw === "string" ? raw.trim() : JSON.stringify(raw)
        if (s === "")
            return ""
        try {
            var nested = typeof raw === "object" ? raw : JSON.parse(s)
            if (nested && typeof nested === "object") {
                if (nested.error) {
                    if (typeof nested.error === "string")
                        return nested.error
                    if (nested.error.message)
                        return String(nested.error.message)
                }
                if (nested.message)
                    return String(nested.message)
                if (nested.detail)
                    return typeof nested.detail === "string" ? nested.detail : JSON.stringify(nested.detail)
            }
        } catch (e) {}
        return s.slice(0, 320)
    }

    function _formatApiError(err) {
        if (!err)
            return ""
        if (typeof err === "string")
            return err
        var base = String(err.message || "")
        var code = err.code !== undefined && err.code !== null ? String(err.code) : ""
        var meta = (err.metadata && typeof err.metadata === "object") ? err.metadata : null
        var prov = meta && meta.provider_name ? String(meta.provider_name) : ""
        var rawDetail = meta ? root._extractRawDetail(meta.raw) : ""

        var tags = []
        if (prov !== "") tags.push(prov)
        if (code !== "") tags.push("HTTP " + code)
        var prefix = base !== "" ? base : "API error"
        if (tags.length > 0)
            prefix += " (" + tags.join(", ") + ")"
        if (rawDetail !== "" && rawDetail !== base)
            return prefix + ": " + rawDetail
        return prefix
    }

    function _consumeChunk(obj) {
        if (obj.error) {
            root._streamError = root._formatApiError(obj.error)
            return
        }
        var text = ""
        if (root.providerKey === "gemini") {
            var cand = obj.candidates && obj.candidates[0]
            var parts = cand && cand.content && cand.content.parts
            if (parts) {
                for (var i = 0; i < parts.length; ++i)
                    if (typeof parts[i].text === "string")
                        text += parts[i].text
            }
            if (obj.usageMetadata && obj.usageMetadata.totalTokenCount)
                root._usageTotal = Number(obj.usageMetadata.totalTokenCount)
            if (obj.promptFeedback && obj.promptFeedback.blockReason)
                root._streamError = "Blocked: " + obj.promptFeedback.blockReason
        } else {
            var ch = obj.choices && obj.choices[0]
            if (ch && ch.delta && typeof ch.delta.content === "string")
                text = ch.delta.content
            if (obj.usage) {
                var u = obj.usage
                root._usageTotal = Number(u.total_tokens || ((u.prompt_tokens || 0) + (u.completion_tokens || 0)))
            }
        }
        if (text !== "") {
            root._assistantBuf += text
            root.messages.setProperty(root._assistantIndex, "content", root._assistantBuf)
        }
    }

    function _onChatLine(line) {
        var raw = String(line || "")
        if (raw.length === 0)
            return
        var ev = null
        try {
            ev = JSON.parse(raw)
        } catch (e) {
            return
        }
        if (!ev || typeof ev !== "object")
            return
        if (ev.type === "error") {
            root._httpStatus = Number(ev.status) || 0
            if (ev.body)
                root._rawBody += String(ev.body) + "\n"
            if (ev.message)
                root._streamError = String(ev.message)
            return
        }
        if (ev.type === "done") {
            if (root._httpStatus === 0)
                root._httpStatus = 200
            return
        }
        if (ev.type !== "line")
            return
        var s = String(ev.line || "")
        if (s.length === 0)
            return
        if (s.indexOf("data:") === 0) {
            var payload = s.slice(5).trim()
            if (payload === "[DONE]" || payload === "")
                return
            try {
                root._consumeChunk(JSON.parse(payload))
            } catch (e) {}
            return
        }
        if (s.charAt(0) === ":" || s.indexOf("event:") === 0 || s.indexOf("id:") === 0 || s.indexOf("retry:") === 0)
            return
        root._rawBody += s + "\n"
    }

    function _errorFromBody() {
        try {
            var j = JSON.parse(root._rawBody)
            if (j.error)
                return root._formatApiError(j.error)
            if (j.message)
                return String(j.message)
        } catch (e) {}
        return String(root._rawBody).trim().slice(0, 320)
    }

    function _onChatExit(code) {
        var idx = root._assistantIndex
        root.streaming = false
        if (idx < 0 || idx >= root.messages.count)
            return
        root.messages.setProperty(idx, "streaming", false)

        var failed = !root._stopped
            && (root._httpStatus >= 400 || root._streamError !== ""
                || (code !== 0 && root._assistantBuf === "")
                || (root._assistantBuf === "" && root._rawBody !== ""))
        if (failed) {
            var detail = root._streamError !== "" ? root._streamError : root._errorFromBody()
            if (detail === "" && root._errBuf !== "")
                detail = root._errBuf.trim().slice(0, 200)
            if (detail === "")
                detail = I18n.t("sidepanel.ai.err_http", { status: root._httpStatus })
            var kind = (root._httpStatus === 401 || root._httpStatus === 403) ? "auth" : "http"
            root.messages.setProperty(idx, "role", "assistant")
            root.messages.setProperty(idx, "content", detail)
            root.messages.setProperty(idx, "isError", true)
            root.messages.setProperty(idx, "errorKind", kind)
            return
        }

        if (root._assistantBuf === "") {
            root.messages.remove(idx)
        }
        var used = root._usageTotal > 0
            ? root._usageTotal
            : root._estimate(root._promptChars + root._assistantBuf.length)
        root.sessionTokens += used
    }

    property Process chatProc: Process {
        stdinEnabled: true
        // Нативний Rust SSE-стрім (`qsua http sse`): без bash/curl, ключ передається лише через stdin.
        command: [Quickshell.shellDir + "/bin/qsua", "http", "sse"]
        onStarted: {
            write(root._pendingConfig)
            root._pendingConfig = ""
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._onChatLine(line) }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._errBuf += String(line) + "\n" }
        }
        onExited: function(code, status) { root._onChatExit(code) }
    }

    Component.onCompleted: readProc.running = true
}
