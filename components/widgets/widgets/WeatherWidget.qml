import QtQuick
import QtQuick.Layouts
import ".."
import "../.."

Item {
    id: root

    property string instanceId: ""
    property var settings: ({})
    property bool previewMode: false
    property string subscriptionKey: ""
    signal settingChanged(string key, var value)

    readonly property bool configured: {
        if ((settings.locationMode || "city") === "coordinates")
            return WeatherService.validCoordinates(settings.latitude, settings.longitude)
        return String(settings.city || "").trim().length > 0
    }
    readonly property string desiredKey: configured ? WeatherService.makeKey(settings || {}) : ""
    readonly property var weather: WeatherService.dataFor(subscriptionKey)
    readonly property string degreeUnit: settings.temperatureUnit === "fahrenheit" ? "°F" : "°C"

    function resubscribe() {
        if (root.previewMode)
            return
        if (root.subscriptionKey)
            WeatherService.unsubscribe(root.subscriptionKey)
        root.subscriptionKey = root.desiredKey
        if (root.subscriptionKey)
            WeatherService.subscribe(root.subscriptionKey, root.settings || {})
    }

    function description(code) {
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

    function glyph(code) {
        if (code === 0) return "󰖙"
        if (code <= 3) return "󰖕"
        if (code === 45 || code === 48) return "󰖑"
        if (code >= 71 && code <= 77) return "󰖘"
        if (code >= 95) return "󰖓"
        return "󰖗"
    }

    onDesiredKeyChanged: Qt.callLater(root.resubscribe)
    Component.onCompleted: root.resubscribe()
    Component.onDestruction: if (root.subscriptionKey) WeatherService.unsubscribe(root.subscriptionKey)

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            Text {
                text: root.weather ? root.glyph(root.weather.weatherCode) : "󰖐"
                color: Theme.accentSapphire
                font.family: Theme.fontMono
                font.pixelSize: Math.max(30, Math.min(58, root.height * 0.28))
            }
            ColumnLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: root.weather && root.weather.city ? root.weather.city
                          : (root.configured ? (root.settings.city || I18n.t("widgets.widgetregistry.weather")) : I18n.t("widgets.widgets.weatherwidget.weather_is_not_configured"))
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 15
                    font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    text: root.weather && !root.weather.loading && !WeatherService.hasError(root.weather)
                          ? root.description(root.weather.weatherCode) : ""
                    color: Theme.textSub
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 12
                }
            }
            WidgetButton {
                text: "↻"
                implicitWidth: 34
                leftPadding: 0
                rightPadding: 0
                enabled: root.configured && root.weather && !root.weather.loading
                onClicked: if (root.subscriptionKey) WeatherService.request(root.subscriptionKey)
            }
        }

        Text {
            Layout.fillWidth: true
            visible: root.configured && root.weather && !root.weather.loading && !WeatherService.hasError(root.weather)
            text: Math.round(root.weather ? root.weather.temperature : 0) + root.degreeUnit
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Math.max(30, Math.min(56, root.height * 0.3))
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
        }

        ColumnLayout {
            visible: !root.configured
            Layout.fillWidth: true
            spacing: 6
            Text {
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                Layout.fillWidth: true
                text: I18n.t("widgets.widgets.weatherwidget.select_a_city_in_the_widget_settings")
                color: Theme.textMuted
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
            }
        }

        ColumnLayout {
            visible: root.configured && (!root.weather || root.weather.loading)
            Layout.fillWidth: true
            spacing: 6
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "󰔟"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 20
                RotationAnimation on rotation {
                    running: parent.visible
                    loops: Animation.Infinite
                    from: 0
                    to: 360
                    duration: 900
                }
            }
            Text {
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                Layout.fillWidth: true
                text: I18n.t("widgets.widgets.weatherwidget.updating_weather")
                color: Theme.textMuted
                horizontalAlignment: Text.AlignHCenter
            }
        }

        ColumnLayout {
            visible: root.configured && root.weather && WeatherService.hasError(root.weather) && !root.weather.loading
            Layout.fillWidth: true
            spacing: 8
            Text {
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                Layout.fillWidth: true
                text: {
                    var _lang = I18n.language
                    return root.weather && WeatherService.hasError(root.weather)
                        ? WeatherService.errorText(root.weather)
                        : I18n.t("widgets.widgets.weatherwidget.weather_unavailable")
                }
                color: Theme.accentRed
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
            }
            WidgetButton {
                Layout.alignment: Qt.AlignHCenter
                text: I18n.t("widgets.widgets.weatherwidget.retry")
                onClicked: if (root.subscriptionKey) WeatherService.request(root.subscriptionKey)
            }
        }
    }
}
