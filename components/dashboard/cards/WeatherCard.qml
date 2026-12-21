import QtQuick 2.15
import QtQuick.Layouts 1.15
import "../.."
import "../../widgets"

Item {
    id: root

    property string sizeKey: "normal"
    property string subscriptionKey: ""

    readonly property bool compact: sizeKey === "compact"
    readonly property string city: String(Config.dashboardWeatherCity || "").trim()
    readonly property string unit: Config.dashboardWeatherUnit === "fahrenheit" ? "fahrenheit" : "celsius"
    readonly property bool configured: city.length > 0
    readonly property var weatherSettings: ({
        locationMode: "city",
        city: root.city,
        latitude: "",
        longitude: "",
        temperatureUnit: root.unit
    })
    readonly property string desiredKey: configured ? WeatherService.makeKey(weatherSettings) : ""
    readonly property var weather: subscriptionKey !== "" ? WeatherService.dataFor(subscriptionKey) : null
    readonly property string degreeUnit: unit === "fahrenheit" ? "°F" : "°C"
    readonly property bool loading: configured && (!weather || weather.loading === true)
    readonly property bool failed: configured && weather && WeatherService.hasError(weather) && !weather.loading
    readonly property bool ready: configured && weather && !weather.loading && !WeatherService.hasError(weather)
    readonly property string statusText: {
        if (!configured) return I18n.t("dashboard.weather_not_configured")
        if (loading) return I18n.t("widgets.widgets.weatherwidget.updating_weather")
        if (failed) return WeatherService.errorText(weather)
        return ""
    }

    function resubscribe() {
        if (root.subscriptionKey !== "") {
            WeatherService.unsubscribe(root.subscriptionKey)
            root.subscriptionKey = ""
        }
        if (root.desiredKey !== "") {
            root.subscriptionKey = root.desiredKey
            WeatherService.subscribe(root.subscriptionKey, root.weatherSettings)
        }
    }

    function glyph(code) {
        if (code === 0) return "󰖙"
        if (code <= 3) return "󰖕"
        if (code === 45 || code === 48) return "󰖑"
        if (code >= 71 && code <= 77) return "󰖘"
        if (code >= 95) return "󰖓"
        return "󰖗"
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
        return I18n.t("dashboard.no_data")
    }

    onDesiredKeyChanged: Qt.callLater(function() { root.resubscribe() })
    Component.onCompleted: root.resubscribe()
    Component.onDestruction: {
        if (root.subscriptionKey !== "")
            WeatherService.unsubscribe(root.subscriptionKey)
    }

    RowLayout {
        anchors.fill: parent
        spacing: root.compact ? 10 : 14

        Rectangle {
            Layout.preferredWidth: root.compact ? 48 : 62
            Layout.preferredHeight: root.compact ? 48 : 62
            Layout.alignment: Qt.AlignVCenter
            radius: Theme.radiusLg
            color: Qt.rgba(Theme.accentSapphire.r, Theme.accentSapphire.g, Theme.accentSapphire.b, 0.12)

            Text {
                anchors.centerIn: parent
                text: root.ready ? root.glyph(root.weather.weatherCode) : "󰖐"
                color: Theme.accentSapphire
                font.family: Theme.fontMono
                font.pixelSize: root.compact ? 26 : 34
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 3

            Item { Layout.fillHeight: true }

            Text {
                Layout.fillWidth: true
                text: root.ready && root.weather.city ? String(root.weather.city) : (root.configured ? root.city : I18n.t("dashboard.card_weather"))
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 14
                font.bold: true
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Text {
                Layout.fillWidth: true
                visible: root.ready
                text: root.ready ? root.description(root.weather.weatherCode) : ""
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                visible: !root.ready
                text: root.statusText
                color: root.failed ? Theme.accentRed : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: 10
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Item { Layout.fillHeight: true }
        }

        ColumnLayout {
            Layout.alignment: Qt.AlignVCenter
            spacing: 4

            Text {
                visible: root.ready
                Layout.alignment: Qt.AlignRight
                text: root.ready ? Math.round(Number(root.weather.temperature) || 0) + root.degreeUnit : ""
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: root.compact ? 24 : 32
                font.bold: true
            }

            Rectangle {
                visible: root.failed || root.loading
                Layout.alignment: Qt.AlignRight
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: retryMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface
                border.color: Theme.glassBorder
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: root.loading ? "…" : "↻"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                }

                MouseArea {
                    id: retryMa
                    anchors.fill: parent
                    enabled: root.failed
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.subscriptionKey !== "") WeatherService.request(root.subscriptionKey)
                }
            }
        }
    }
}
