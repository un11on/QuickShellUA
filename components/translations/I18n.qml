pragma Singleton
import QtQuick 2.15
import "I18nCore.js" as Core

// QML-facing localization singleton. Every function reads the reactive
// `language` property before delegating to Core, so QML bindings that call
// I18n.t()/I18n.plural() re-evaluate immediately after a live switch.
QtObject {
    id: i18n

    property string language: "en"

    function t(key, params) {
        var _lang = language
        return Core.t(key, params)
    }

    function plural(key, count, params) {
        var _lang = language
        return Core.plural(key, count, params)
    }

    function setLanguage(lang) {
        var normalized = Core.normalizeLanguage(lang)
        Core.setLanguage(normalized)
        if (language !== normalized)
            language = normalized
    }

    Component.onCompleted: Core.setLanguage(Core.normalizeLanguage(language))
    onLanguageChanged: Core.setLanguage(Core.normalizeLanguage(language))
}
