import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."
import ".."

ColumnLayout {
    id: root

    required property string instanceId
    required property var definition
    spacing: 10

    property string draftCity: ""
    property string draftLatitude: ""
    property string draftLongitude: ""
    property string draftMode: "city"
    property string draftUnit: "celsius"
    property var citySuggestions: []
    property string citySearchErrorKey: ""
    property var citySearchErrorParams: ({})
    readonly property string citySearchError: citySearchErrorKey === ""
        ? "" : I18n.t(citySearchErrorKey, citySearchErrorParams)
    property bool citySearchRunning: false
    property bool suggestionSelected: false
    property int searchGeneration: 0

    readonly property bool hasUnsavedWeatherChanges: {
        if (!root.record || !root.record.instanceSettings || !root.definition
                || root.definition.id !== "weather")
            return false
        var s = root.record.instanceSettings
        return root.draftCity !== String(s.city || "")
                || root.draftLatitude !== String(s.latitude || "")
                || root.draftLongitude !== String(s.longitude || "")
                || root.draftMode !== String(s.locationMode || "city")
                || root.draftUnit !== String(s.temperatureUnit || "celsius")
    }

    readonly property var record: {
        WidgetManager.revision
        return WidgetManager.snapshot(root.instanceId)
    }

    function setCityError(key, params) {
        root.citySearchErrorKey = key || ""
        root.citySearchErrorParams = params || ({})
    }

    function syncDrafts() {
        if (!root.record || !root.record.instanceSettings || !root.definition
                || root.definition.id !== "weather")
            return
        var values = root.record.instanceSettings
        root.draftCity = String(values.city || "")
        root.draftLatitude = String(values.latitude || "")
        root.draftLongitude = String(values.longitude || "")
        root.draftMode = String(values.locationMode || "city")
        root.draftUnit = String(values.temperatureUnit || "celsius")
        root.suggestionSelected = root.draftLatitude.length > 0 && root.draftLongitude.length > 0
    }

    function suggestionLabel(item) {
        var parts = [item.name]
        if (item.admin1) parts.push(item.admin1)
        if (item.country) parts.push(item.country)
        return parts.join(", ")
    }

    function searchCities() {
        var query = root.draftCity.trim()
        root.searchGeneration++
        var generation = root.searchGeneration
        root.citySuggestions = []
        root.setCityError("")
        if (query.length < 2 || root.draftMode !== "city") {
            root.citySearchRunning = false
            return
        }

        root.citySearchRunning = true
        HttpClient.get("https://geocoding-api.open-meteo.com/v1/search", {
            timeout: 10,
            query: { count: "5", language: "uk", name: query }
        }, function(res) {
            if (generation !== root.searchGeneration)
                return
            root.citySearchRunning = false
            if (res.ok) {
                try {
                    var json = JSON.parse(res.body)
                    root.citySuggestions = json.results || []
                    if (root.citySuggestions.length === 0)
                        root.setCityError("widgets.widgetsettingeditor.city_not_found")
                } catch (e) {
                    root.setCityError("widgets.widgetsettingeditor.invalid_geocoder_response")
                }
            } else if (res.timeout) {
                root.setCityError("widgets.widgetsettingeditor.city_search_timeout")
            } else if (res.status === 0) {
                root.setCityError("widgets.widgetsettingeditor.no_internet_connection")
            } else {
                root.setCityError("widgets.widgetsettingeditor.geocoder_http_error_value",
                                  { status: res.status })
            }
        })
    }

    function chooseSuggestion(item) {
        root.draftCity = root.suggestionLabel(item)
        root.draftLatitude = String(item.latitude)
        root.draftLongitude = String(item.longitude)
        root.suggestionSelected = true
        root.citySuggestions = []
        root.setCityError("")
    }

    function commitWeatherSettings(patch) {
        WidgetManager.updateSettings(root.instanceId, patch)
        var key = WeatherService.makeKey(patch)
        if (key)
            Qt.callLater(function() { WeatherService.request(key) })
    }

    function saveWeatherSettings() {
        var city = root.draftCity.trim()
        if (root.draftMode === "city" && !city) {
            root.commitWeatherSettings({
                locationMode: "city", city: "", latitude: "", longitude: "",
                temperatureUnit: root.draftUnit
            })
            root.setCityError("widgets.widgetsettingeditor.choose_a_city")
            return
        }

        if (root.draftMode === "coordinates") {
            var latitude = parseFloat(root.draftLatitude)
            var longitude = parseFloat(root.draftLongitude)
            if (isNaN(latitude) || isNaN(longitude)
                    || latitude < -90 || latitude > 90
                    || longitude < -180 || longitude > 180) {
                root.setCityError("widgets.widgetsettingeditor.enter_valid_coordinates")
                return
            }
            root.commitWeatherSettings({
                locationMode: "coordinates", city: city,
                latitude: String(latitude), longitude: String(longitude),
                temperatureUnit: root.draftUnit
            })
            root.setCityError("")
            return
        }

        if (root.suggestionSelected && root.draftLatitude && root.draftLongitude) {
            root.commitWeatherSettings({
                locationMode: "city", city: city,
                latitude: root.draftLatitude, longitude: root.draftLongitude,
                temperatureUnit: root.draftUnit
            })
            root.setCityError("")
            return
        }

        // Explicit Save also resolves and persists coordinates when the user
        // typed a city but did not click a suggestion.
        root.citySearchRunning = true
        HttpClient.get("https://geocoding-api.open-meteo.com/v1/search", {
            timeout: 10,
            query: { count: "1", language: "uk", name: city }
        }, function(res) {
            root.citySearchRunning = false
            if (res.ok) {
                try {
                    var json = JSON.parse(res.body)
                    if (!json.results || json.results.length === 0) {
                        root.setCityError("widgets.widgetsettingeditor.city_not_found")
                        return
                    }
                    root.chooseSuggestion(json.results[0])
                    root.commitWeatherSettings({
                        locationMode: "city", city: root.draftCity,
                        latitude: root.draftLatitude, longitude: root.draftLongitude,
                        temperatureUnit: root.draftUnit
                    })
                } catch (e) {
                    root.setCityError("widgets.widgetsettingeditor.invalid_geocoder_response")
                }
            } else if (res.timeout) {
                root.setCityError("widgets.widgetsettingeditor.city_search_timeout")
            } else if (res.status === 0) {
                root.setCityError("widgets.widgetsettingeditor.no_internet_connection")
            } else {
                root.setCityError("widgets.widgetsettingeditor.geocoder_http_error_value",
                                  { status: res.status })
            }
        })
    }

    onInstanceIdChanged: Qt.callLater(root.syncDrafts)
    onDefinitionChanged: Qt.callLater(root.syncDrafts)
    Component.onCompleted: Qt.callLater(root.syncDrafts)

    // --- Допоміжні функції для типів number / color / choice ---
    function settingOptions(entry) {
        return entry && entry.options ? entry.options : []
    }

    function settingLabels(entry) {
        var options = root.settingOptions(entry)
        var labels = entry && entry.optionLabels ? entry.optionLabels : null
        var out = []
        for (var i = 0; i < options.length; ++i) {
            out.push(labels && i < labels.length ? String(labels[i]) : String(options[i]))
        }
        return out
    }

    function settingChoiceIndex(entry, current) {
        return Math.max(0, root.settingOptions(entry).indexOf(String(current)))
    }

    function numberValue(entry, current) {
        var n = Number(current)
        if (current === undefined || current === null || current === "" || !isFinite(n)) {
            var min = entry && entry.min !== undefined ? Number(entry.min) : 0
            var max = entry && entry.max !== undefined ? Number(entry.max) : 100
            n = isFinite(min) ? min : 0
            if (isFinite(max))
                n = Math.min(max, n)
        }
        return n
    }

    function roundNumber(entry, value) {
        var min = entry && entry.min !== undefined ? Number(entry.min) : 0
        var step = entry && entry.step !== undefined ? Number(entry.step) : 1
        var n = Number(value)
        if (!isFinite(n))
            return min
        if (isFinite(step) && step > 0)
            n = min + Math.round((n - min) / step) * step
        return Math.round(n * 1000000) / 1000000
    }

    function formatNumber(entry, value) {
        var n = root.numberValue(entry, value)
        var step = entry && entry.step !== undefined ? Number(entry.step) : 1
        var decimals = (isFinite(step) && step > 0 && step < 1) ? 2 : 0
        var s = n.toFixed(decimals)
        if (decimals > 0)
            s = s.replace(/0+$/, "").replace(/\.$/, "")
        var suffix = entry && entry.suffix ? String(entry.suffix) : ""
        return s + suffix
    }

    function validHexColor(value) {
        return /^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.test(String(value || ""))
    }

    function fallbackColorFor(key) {
        return key === "activeColor" ? Theme.accent : Theme.text
    }

    Timer {
        id: searchTimer
        interval: 500
        repeat: false
        onTriggered: root.searchCities()
    }

    Text {
        Layout.fillWidth: true
        text: root.definition
            ? I18n.t("widgets.widgetsettingeditor.widget_title", {
                  name: root.definition.name
              })
            : I18n.t("dashboardmenu.settings")
        color: Theme.text
        font.family: Theme.fontFamily
        font.pixelSize: 14
        font.bold: true
    }

    ColumnLayout {
        visible: root.definition && root.definition.id === "weather"
        Layout.fillWidth: true
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            Text { text: I18n.t("widgets.widgetsettingeditor.location"); color: Theme.textSub; Layout.fillWidth: true }
            WidgetComboBox {
                Layout.preferredWidth: 180
                model: ["city", "coordinates"]
                displayText: currentText === "coordinates" ? I18n.t("widgets.widgetsettingeditor.coordinates") : I18n.t("widgets.widgetregistry.city")
                currentIndex: Math.max(0, model.indexOf(root.draftMode))
                onActivated: function(index) {
                    root.draftMode = model[index]
                    root.citySuggestions = []
                    root.setCityError("")
                }
            }
        }

        WidgetTextField {
            Layout.fillWidth: true
            placeholderText: I18n.t("widgets.widgetsettingeditor.city_placeholder")
            text: root.draftCity
            onTextEdited: {
                root.draftCity = text
                root.suggestionSelected = false
                root.draftLatitude = ""
                root.draftLongitude = ""
                searchTimer.restart()
            }
        }

        RowLayout {
            visible: root.draftMode === "coordinates"
            Layout.fillWidth: true
            WidgetTextField {
                Layout.fillWidth: true
                placeholderText: I18n.t("widgets.widgetregistry.latitude")
                text: root.draftLatitude
                onTextEdited: root.draftLatitude = text
            }
            WidgetTextField {
                Layout.fillWidth: true
                placeholderText: I18n.t("widgets.widgetregistry.longitude")
                text: root.draftLongitude
                onTextEdited: root.draftLongitude = text
            }
        }

        ColumnLayout {
            visible: root.citySuggestions.length > 0 && root.draftMode === "city"
            Layout.fillWidth: true
            spacing: 4
            Repeater {
                model: root.citySuggestions
                delegate: WidgetButton {
                    required property var modelData
                    Layout.fillWidth: true
                    text: root.suggestionLabel(modelData)
                    onClicked: root.chooseSuggestion(modelData)
                }
            }
        }

        Text {
            visible: root.citySearchRunning
            text: I18n.t("widgets.widgetsettingeditor.search_city")
            color: Theme.accent
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            SequentialAnimation on opacity {
                running: parent.visible
                loops: Animation.Infinite
                NumberAnimation { to: 0.35; duration: 600 }
                NumberAnimation { to: 1; duration: 600 }
            }
        }

        Text {
            visible: root.citySearchError.length > 0
            Layout.fillWidth: true
            text: root.citySearchError
            color: Theme.accentRed
            wrapMode: Text.WordWrap
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
        }

        RowLayout {
            Layout.fillWidth: true
            Text { text: I18n.t("settings.systemmonitorpage.temperature"); color: Theme.textSub; Layout.fillWidth: true }
            WidgetComboBox {
                Layout.preferredWidth: 150
                model: ["celsius", "fahrenheit"]
                displayText: currentText === "fahrenheit" ? "°F" : "°C"
                currentIndex: Math.max(0, model.indexOf(root.draftUnit))
                onActivated: function(index) { root.draftUnit = model[index] }
            }
        }

        WidgetButton {
            Layout.fillWidth: true
            tone: "accent"
            text: root.citySearchRunning ? I18n.t("widgets.widgetsettingeditor.please_wait") : (root.hasUnsavedWeatherChanges ? I18n.t("widgets.widgetsettingeditor.save_refresh") : I18n.t("widgets.widgetsettingeditor.save_refresh"))
            enabled: !root.citySearchRunning
            onClicked: root.saveWeatherSettings()
        }

        Text {
            visible: root.hasUnsavedWeatherChanges && !root.citySearchRunning
            Layout.fillWidth: true
            text: I18n.t("settings.keyboardpage.unsaved_changes")
            color: Theme.accent
            font.family: Theme.fontFamily
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            font.italic: true
        }
    }

    Repeater {
        model: root.definition && root.definition.id !== "weather" ? root.definition.settings : []

        delegate: RowLayout {
            id: settingRow
            required property var modelData
            Layout.fillWidth: true
            spacing: 10

            readonly property var currentValue: root.record && root.record.instanceSettings
                    ? root.record.instanceSettings[modelData.key] : undefined

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: settingRow.modelData.label
                color: Theme.textSub
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            WidgetSwitch {
                visible: settingRow.modelData.type === "bool"
                checked: settingRow.currentValue === true
                onToggled: WidgetManager.updateSetting(root.instanceId,
                                                        settingRow.modelData.key,
                                                        checked)
            }

            WidgetTextField {
                visible: settingRow.modelData.type === "string"
                Layout.preferredWidth: 210
                text: settingRow.currentValue === undefined ? "" : String(settingRow.currentValue)
                onEditingFinished: WidgetManager.updateSetting(root.instanceId,
                                                                 settingRow.modelData.key,
                                                                 text.trim())
            }

            // Segmented button row for compact choice fields (<= 4 options, e.g. Bars | Mirror | Wave)
            RowLayout {
                visible: settingRow.modelData.type === "choice"
                    && root.settingOptions(settingRow.modelData).length > 0
                    && root.settingOptions(settingRow.modelData).length <= 4
                spacing: 6

                Repeater {
                    model: (settingRow.modelData.type === "choice"
                        && root.settingOptions(settingRow.modelData).length <= 4)
                        ? root.settingOptions(settingRow.modelData).length : 0

                    delegate: Rectangle {
                        id: segBtn
                        required property int index
                        readonly property var optVal: root.settingOptions(settingRow.modelData)[index]
                        readonly property string optLabel: root.settingLabels(settingRow.modelData)[index] || String(optVal)
                        readonly property bool selected: String(settingRow.currentValue || "") === String(optVal)

                        implicitWidth: segTxt.implicitWidth + 18
                        implicitHeight: 28
                        radius: Theme.radiusSm
                        color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : (segMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface)
                        border.color: selected ? Theme.accent : Theme.softBorder
                        border.width: 1

                        Text {
                            id: segTxt
                            anchors.centerIn: parent
                            text: segBtn.optLabel
                            color: segBtn.selected ? Theme.text : Theme.textSub
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.weight: segBtn.selected ? Theme.fontWeightBold : Theme.fontWeightRegular
                        }

                        MouseArea {
                            id: segMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WidgetManager.updateSetting(root.instanceId,
                                                                   settingRow.modelData.key,
                                                                   segBtn.optVal)
                        }
                    }
                }
            }

            WidgetComboBox {
                visible: settingRow.modelData.type === "choice"
                    && root.settingOptions(settingRow.modelData).length > 4
                Layout.preferredWidth: 190
                model: root.settingLabels(settingRow.modelData)
                currentIndex: root.settingChoiceIndex(settingRow.modelData, settingRow.currentValue)
                onActivated: function(index) {
                    var options = root.settingOptions(settingRow.modelData)
                    if (index >= 0 && index < options.length) {
                        WidgetManager.updateSetting(root.instanceId,
                                                    settingRow.modelData.key,
                                                    options[index])
                    }
                }
            }

            RowLayout {
                visible: settingRow.modelData.type === "number"
                Layout.preferredWidth: 230
                spacing: 8

                Slider {
                    id: numberSlider
                    Layout.fillWidth: true
                    Layout.preferredWidth: 150
                    from: settingRow.modelData.min !== undefined ? Number(settingRow.modelData.min) : 0
                    to: settingRow.modelData.max !== undefined ? Number(settingRow.modelData.max) : 100
                    stepSize: settingRow.modelData.step !== undefined ? Number(settingRow.modelData.step) : 1
                    snapMode: Slider.SnapAlways
                    value: root.numberValue(settingRow.modelData, settingRow.currentValue)
                    onMoved: {
                        WidgetManager.updateSetting(root.instanceId,
                                                    settingRow.modelData.key,
                                                    root.roundNumber(settingRow.modelData, value))
                    }

                    background: Rectangle {
                        x: numberSlider.leftPadding
                        y: numberSlider.topPadding + numberSlider.availableHeight / 2 - height / 2
                        implicitWidth: 150
                        implicitHeight: 4
                        width: numberSlider.availableWidth
                        height: implicitHeight
                        radius: 2
                        color: Theme.glassBorder

                        Rectangle {
                            width: numberSlider.visualPosition * parent.width
                            height: parent.height
                            radius: 2
                            color: Theme.accent
                        }
                    }

                    handle: Rectangle {
                        x: numberSlider.leftPadding
                           + numberSlider.visualPosition * (numberSlider.availableWidth - width)
                        y: numberSlider.topPadding + numberSlider.availableHeight / 2 - height / 2
                        implicitWidth: 14
                        implicitHeight: 14
                        radius: 7
                        color: numberSlider.pressed ? Theme.accent : Theme.text
                        border.color: Theme.accent
                        border.width: 2
                    }
                }

                Text {
                    Layout.preferredWidth: 48
                    horizontalAlignment: Text.AlignRight
                    text: root.formatNumber(settingRow.modelData, settingRow.currentValue)
                    color: Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }

            RowLayout {
                visible: settingRow.modelData.type === "color"
                Layout.preferredWidth: 230
                spacing: 8

                Rectangle {
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    radius: Theme.radiusSm
                    color: root.validHexColor(settingRow.currentValue)
                           ? String(settingRow.currentValue)
                           : root.fallbackColorFor(settingRow.modelData.key)
                    border.color: Theme.glassBorderHover
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        visible: !root.validHexColor(settingRow.currentValue)
                        text: "A"
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                    }
                }

                WidgetTextField {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 170
                    placeholderText: I18n.t("widgets.widgetsettingeditor.rrggbb_or_empty")
                    text: settingRow.currentValue === undefined ? "" : String(settingRow.currentValue)
                    onEditingFinished: {
                        var cleaned = text.trim()
                        if (cleaned.length === 0 || root.validHexColor(cleaned)) {
                            WidgetManager.updateSetting(root.instanceId,
                                                        settingRow.modelData.key,
                                                        cleaned)
                        } else {
                            text = settingRow.currentValue === undefined
                                   ? "" : String(settingRow.currentValue)
                        }
                    }
                }
            }
        }
    }
}
