pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// WeatherForecastService — розширений прогноз (поточна погода + 24 години +
// 7 днів) з Open-Meteo для вкладки «Погода» бічної панелі.
//
// Використовує ті самі endpoints/геокодер, що й віджет погоди, але додає
// hourly/daily та метрики. Кеш 20 хв; жодних таймерів — 0% CPU у простої:
// оновлення лише при відкритті вкладки або за кнопкою.
// ============================================================================
QtObject {
    id: root

    readonly property var cfg: (Config.settings && Config.settings.SidePanel) ? Config.settings.SidePanel : ({})
    readonly property string city: String(cfg.weatherCity || "")
    readonly property string unit: String(cfg.weatherUnit || "celsius") === "fahrenheit" ? "fahrenheit" : "celsius"
    readonly property string unitSymbol: root.unit === "fahrenheit" ? "°F" : "°C"

    property bool loading: false
    property string errorText: ""
    property string locationLabel: ""
    property var current: null      // { temp, feels, humidity, pressure, windSpeed, windDir, code, isDay }
    property var hourly: []         // [{ time, hourLabel, temp, code, precip, isDay }]
    property var daily: []          // [{ date, temp max/min, code, precip, sunrise, sunset, uv }]
    property double lastUpdated: 0
    readonly property int cacheMs: 20 * 60 * 1000

    function describe(code) {
        if (code === 0) return I18n.t("widgets.widgets.weatherwidget.clear")
        if (code === 1 || code === 2) return I18n.t("widgets.widgets.weatherwidget.partly_cloudy")
        if (code === 3) return I18n.t("widgets.widgets.weatherwidget.cloudy")
        if (code === 45 || code === 48) return I18n.t("widgets.widgets.weatherwidget.fog")
        if (code >= 51 && code <= 67) return I18n.t("widgets.widgets.weatherwidget.rain")
        if (code >= 71 && code <= 77) return I18n.t("widgets.widgets.weatherwidget.snow")
        if (code >= 80 && code <= 82) return I18n.t("widgets.widgets.weatherwidget.downpour")
        if (code >= 95) return I18n.t("widgets.widgets.weatherwidget.thunderstorm")
        return I18n.t("system.batterytab.unknown")
    }

    function glyph(code, isDay) {
        if (code === 0) return isDay === false ? "󰖔" : "󰖙"
        if (code <= 3) return isDay === false ? "󰼱" : "󰖕"
        if (code === 45 || code === 48) return "󰖑"
        if (code >= 71 && code <= 77) return "󰖘"
        if (code >= 95) return "󰖓"
        return "󰖗"
    }

    function setCity(name) {
        var c = String(name || "").trim()
        if (c === "")
            return
        Config.setProp("SidePanel.weatherCity", c)
        Config.setProp("SidePanel.weatherResolvedCity", "")
        root.refresh(true)
    }

    function setUnit(u) {
        Config.setProp("SidePanel.weatherUnit", u === "fahrenheit" ? "fahrenheit" : "celsius")
        root.refresh(true)
    }

    function ensureLoaded() {
        if (root.loading)
            return
        if (root.current && (Date.now() - root.lastUpdated) < root.cacheMs)
            return
        root.refresh(false)
    }

    function refresh(force) {
        if (root.loading)
            return
        if (force !== true && root.current && (Date.now() - root.lastUpdated) < root.cacheMs)
            return
        if (root.city === "") {
            root.errorText = I18n.t("sidepanel.weather.err_no_city")
            return
        }
        root.loading = true
        root.errorText = ""

        var resolved = String(cfg.weatherResolvedCity || "")
        var lat = Number(cfg.weatherLat)
        var lon = Number(cfg.weatherLon)
        if (resolved === root.city && (lat !== 0 || lon !== 0)) {
            root.locationLabel = String(cfg.weatherLabel || root.city)
            root._forecast(lat, lon)
            return
        }

        var geo = new XMLHttpRequest()
        geo.open("GET", "https://geocoding-api.open-meteo.com/v1/search?count=1&language="
                 + (Config.interfaceLanguage === "uk" ? "uk" : "en")
                 + "&name=" + encodeURIComponent(root.city), true)
        geo.timeout = 10000
        geo.onerror = function() { root._fail(I18n.t("sidepanel.weather.err_network")) }
        geo.ontimeout = function() { root._fail(I18n.t("sidepanel.weather.err_network")) }
        geo.onreadystatechange = function() {
            if (geo.readyState !== XMLHttpRequest.DONE || geo.status === 0)
                return
            if (geo.status < 200 || geo.status >= 300) {
                root._fail(I18n.t("sidepanel.weather.err_network"))
                return
            }
            try {
                var json = JSON.parse(geo.responseText)
                if (!json.results || json.results.length === 0) {
                    root._fail(I18n.t("sidepanel.weather.err_city_not_found"))
                    return
                }
                var r = json.results[0]
                var label = r.name + (r.country ? ", " + r.country : "")
                root.locationLabel = label
                Config.setProp("SidePanel.weatherLat", Number(r.latitude))
                Config.setProp("SidePanel.weatherLon", Number(r.longitude))
                Config.setProp("SidePanel.weatherLabel", label)
                Config.setProp("SidePanel.weatherResolvedCity", root.city)
                root._forecast(Number(r.latitude), Number(r.longitude))
            } catch (e) {
                root._fail(I18n.t("sidepanel.weather.err_network"))
            }
        }
        geo.send()
    }

    function _fail(msg) {
        root.loading = false
        root.errorText = msg
    }

    function _forecast(lat, lon) {
        var url = "https://api.open-meteo.com/v1/forecast"
            + "?latitude=" + encodeURIComponent(lat) + "&longitude=" + encodeURIComponent(lon)
            + "&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,"
            + "wind_speed_10m,wind_direction_10m,surface_pressure,is_day"
            + "&hourly=temperature_2m,weather_code,precipitation_probability,is_day"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,"
            + "uv_index_max,precipitation_probability_max"
            + "&timezone=auto&forecast_days=7&wind_speed_unit=ms"
            + "&temperature_unit=" + root.unit

        var xhr = new XMLHttpRequest()
        xhr.open("GET", url, true)
        xhr.timeout = 12000
        xhr.onerror = function() { root._fail(I18n.t("sidepanel.weather.err_network")) }
        xhr.ontimeout = function() { root._fail(I18n.t("sidepanel.weather.err_network")) }
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr.status === 0)
                return
            if (xhr.status < 200 || xhr.status >= 300) {
                root._fail(I18n.t("sidepanel.weather.err_network"))
                return
            }
            try {
                root._ingest(JSON.parse(xhr.responseText))
            } catch (e) {
                root._fail(I18n.t("sidepanel.weather.err_network"))
            }
        }
        xhr.send()
    }

    function _hhmm(iso) {
        var s = String(iso || "")
        var t = s.indexOf("T")
        return t >= 0 ? s.slice(t + 1, t + 6) : s
    }

    function _ingest(j) {
        var c = j.current
        if (!c)
            throw new Error("no current")
        var d = j.daily || {}
        var h = j.hourly || {}

        root.current = {
            temp: Number(c.temperature_2m),
            feels: Number(c.apparent_temperature),
            humidity: Number(c.relative_humidity_2m),
            pressure: Number(c.surface_pressure),
            windSpeed: Number(c.wind_speed_10m),
            windDir: Number(c.wind_direction_10m),
            code: Number(c.weather_code),
            isDay: Number(c.is_day) === 1
        }

        var daily = []
        var dt = d.time || []
        for (var i = 0; i < dt.length; ++i) {
            daily.push({
                date: String(dt[i]),
                max: Number(d.temperature_2m_max[i]),
                min: Number(d.temperature_2m_min[i]),
                code: Number(d.weather_code[i]),
                precip: Number((d.precipitation_probability_max || [])[i] || 0),
                sunrise: root._hhmm((d.sunrise || [])[i]),
                sunset: root._hhmm((d.sunset || [])[i]),
                uv: Number((d.uv_index_max || [])[i] || 0)
            })
        }
        root.daily = daily

        var hourly = []
        var ht = h.time || []
        var nowHour = String(c.time || "").slice(0, 13)
        var start = 0
        for (var k = 0; k < ht.length; ++k) {
            if (String(ht[k]).slice(0, 13) >= nowHour) {
                start = k
                break
            }
        }
        for (var n = start; n < Math.min(ht.length, start + 24); ++n) {
            hourly.push({
                hourLabel: root._hhmm(ht[n]),
                temp: Number(h.temperature_2m[n]),
                code: Number(h.weather_code[n]),
                precip: Number((h.precipitation_probability || [])[n] || 0),
                isDay: Number((h.is_day || [])[n]) === 1
            })
        }
        root.hourly = hourly

        root.lastUpdated = Date.now()
        root.loading = false
        root.errorText = ""
    }
}
