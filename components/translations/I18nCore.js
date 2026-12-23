.pragma library
// ============================================================================
// I18nCore — shared localization state and lookup helpers for QuickShellUA.
//
// QML code must call I18n.t()/I18n.plural() (I18n.qml), not this module
// directly, so property bindings register a dependency on I18n.language.
// Plain .pragma library JS modules may import this file directly; QML
// bindings that call those JS modules must read I18n.language as well.
// ============================================================================
.import "uk.js" as Uk
.import "en.js" as En

var SUPPORTED_LANGUAGES = ["en", "uk"]
var FALLBACK_LANGUAGE = "en"

var _language = "en"
var _warnedMissing = ({})

function normalizeLanguage(lang) {
    var value = String(lang === undefined || lang === null ? "" : lang)
        .trim().toLowerCase().replace(/_/g, "-")
    if (value.indexOf("-") >= 0)
        value = value.split("-")[0]
    return SUPPORTED_LANGUAGES.indexOf(value) >= 0 ? value : FALLBACK_LANGUAGE
}

function setLanguage(lang) {
    _language = normalizeLanguage(lang)
    return _language
}

function getLanguage() {
    return _language
}

function _dictionaryFor(lang) {
    if (lang === "uk")
        return Uk.dict
    return En.dict
}

function _lookup(lang, key) {
    var node = _dictionaryFor(lang)
    var parts = String(key).split(".")
    for (var i = 0; i < parts.length; ++i) {
        if (node === null || node === undefined || typeof node !== "object"
                || !Object.prototype.hasOwnProperty.call(node, parts[i]))
            return undefined
        node = node[parts[i]]
    }
    return node
}

function _humanizeKey(key) {
    var parts = String(key).split(".")
    var leaf = parts.length > 0 ? parts[parts.length - 1] : String(key)
    leaf = leaf.replace(/[_\-]+/g, " ").replace(/\s+/g, " ").trim()
    if (leaf.length === 0)
        return "Text unavailable"
    return leaf.charAt(0).toUpperCase() + leaf.substring(1)
}

function _warnMissingOnce(key, lang, hadFallback) {
    var marker = lang + "\u0000" + key
    if (_warnedMissing[marker])
        return
    _warnedMissing[marker] = true
    if (hadFallback) {
        console.warn("I18n: missing translation '" + key + "' for '" + lang
            + "', using '" + FALLBACK_LANGUAGE + "' fallback")
    } else {
        console.warn("I18n: missing translation '" + key + "' for '" + lang + "' and '"
            + FALLBACK_LANGUAGE + "'")
    }
}

function _stringValue(value, key, lang, forPlural) {
    if (typeof value === "string")
        return value
    if (value && typeof value === "object") {
        if (forPlural) {
            if (typeof value.other === "string")
                return value.other
            for (var k in value) {
                if (typeof value[k] === "string")
                    return value[k]
            }
        } else if (typeof value.other === "string") {
            return value.other
        }
    }
    return undefined
}

function interpolate(template, params) {
    if (!params || typeof template !== "string")
        return String(template === undefined || template === null ? "" : template)
    return template.replace(/\{([a-zA-Z0-9_]+)\}/g, function(match, name) {
        if (params[name] === undefined || params[name] === null)
            return match
        return String(params[name])
    })
}

function resolveString(key, lang, forPlural) {
    var current = _stringValue(_lookup(lang, key), key, lang, forPlural)
    if (current !== undefined)
        return current

    var fallback = _stringValue(_lookup(FALLBACK_LANGUAGE, key), key, FALLBACK_LANGUAGE, forPlural)
    if (fallback !== undefined) {
        _warnMissingOnce(key, lang, true)
        return fallback
    }

    _warnMissingOnce(key, lang, false)
    return _humanizeKey(key)
}

function t(key, params) {
    var lang = _language
    var template = resolveString(key, lang, false)
    return interpolate(template, params)
}

function _pluralCategory(lang, count) {
    var n = Math.abs(Number(count))
    if (!isFinite(n))
        n = 0
    if (lang === "en")
        return n === 1 ? "one" : "other"
    if (lang === "uk") {
        var mod10 = Math.floor(n) % 10
        var mod100 = Math.floor(n) % 100
        if (mod10 === 1 && mod100 !== 11)
            return "one"
        if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14))
            return "few"
        return "many"
    }
    return n === 1 ? "one" : "other"
}

function _pluralTemplate(key, lang, count) {
    var raw = _lookup(lang, key)
    if (typeof raw === "string")
        return raw
    if (raw && typeof raw === "object") {
        var cat = _pluralCategory(lang, count)
        if (typeof raw[cat] === "string")
            return raw[cat]
        if (cat === "few" && typeof raw.many === "string")
            return raw.many
        if (typeof raw.other === "string")
            return raw.other
        if (typeof raw.one === "string")
            return raw.one
        for (var k in raw) {
            if (typeof raw[k] === "string")
                return raw[k]
        }
    }
    return undefined
}

function plural(key, count, params) {
    var lang = _language
    var merged = {}
    if (params && typeof params === "object") {
        for (var p in params) {
            if (Object.prototype.hasOwnProperty.call(params, p))
                merged[p] = params[p]
        }
    }
    merged.count = count

    var template = _pluralTemplate(key, lang, count)
    if (template !== undefined)
        return interpolate(template, merged)

    var fallback = _pluralTemplate(key, FALLBACK_LANGUAGE, count)
    if (fallback !== undefined) {
        _warnMissingOnce(key, lang, true)
        return interpolate(fallback, merged)
    }

    _warnMissingOnce(key, lang, false)
    return _humanizeKey(key)
}

function hasKey(key) {
    return _lookup(FALLBACK_LANGUAGE, key) !== undefined || _lookup("en", key) !== undefined
}
