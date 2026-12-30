import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

// ============================================================================
// WeatherTab — розширений прогноз: головна картка, метрики, 24 години, 7 днів.
// Дані з WeatherForecastService (Open-Meteo, кеш 20 хв, без таймерів).
// ============================================================================
Item {
    id: tab

    property bool editingCity: false

    readonly property var cur: WeatherForecastService.current
    readonly property var days: WeatherForecastService.daily
    readonly property string unitSym: WeatherForecastService.unitSymbol
    readonly property var localeObj: Qt.locale(Config.interfaceLanguage === "uk" ? "uk_UA" : "en_US")

    readonly property real rangeMin: {
        var m = 1e9
        for (var i = 0; i < tab.days.length; ++i)
            m = Math.min(m, tab.days[i].min)
        return m === 1e9 ? 0 : m
    }
    readonly property real rangeMax: {
        var m = -1e9
        for (var i = 0; i < tab.days.length; ++i)
            m = Math.max(m, tab.days[i].max)
        return m === -1e9 ? 1 : m
    }

    Component.onCompleted: WeatherForecastService.ensureLoaded()

    function dayName(iso, index) {
        if (index === 0)
            return I18n.t("sidepanel.weather.today")
        var d = new Date(iso + "T12:00:00")
        return tab.localeObj.dayName(d.getDay(), Locale.ShortFormat)
    }
    function deg(v) { return Math.round(v) + "°" }

    component Tile: Rectangle {
        id: tile
        property string icon: ""
        property string label: ""
        property string value: ""
        property string extra: ""
        property real arrowRotation: -1
        Layout.fillWidth: true
        implicitHeight: 62
        radius: Theme.radiusMd
        color: Theme.glassCard
        border.color: Theme.softBorder
        border.width: 1

        RowLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 10
            Text {
                text: tile.icon
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 22
                Layout.alignment: Qt.AlignVCenter
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    text: tile.label
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
                RowLayout {
                    spacing: 4
                    Text {
                        text: tile.value
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                        font.bold: true
                    }
                    Text {
                        visible: tile.arrowRotation >= 0
                        text: "↑"
                        rotation: tile.arrowRotation + 180
                        color: Theme.accentSecondary
                        font.pixelSize: 13
                        font.bold: true
                    }
                    Text {
                        visible: tile.extra !== ""
                        text: tile.extra
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                    }
                }
            }
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: col.implicitHeight + 8
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

        ColumnLayout {
            id: col
            width: flick.width
            spacing: 10

            // ---------------------------------------------------------- main card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: mainCol.implicitHeight + 28
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Theme.glassBorderFocus
                border.width: 1

                ColumnLayout {
                    id: mainCol
                    x: 16; y: 14
                    width: parent.width - 32
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            visible: !tab.editingCity
                            Layout.fillWidth: true
                            text: "󰍎 " + (WeatherForecastService.locationLabel !== "" ? WeatherForecastService.locationLabel
                                           : (WeatherForecastService.city || I18n.t("sidepanel.weather.choose_city")))
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            font.bold: true
                            elide: Text.ElideRight
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { tab.editingCity = true; cityInput.text = WeatherForecastService.city; cityInput.forceActiveFocus(); cityInput.selectAll() }
                            }
                        }

                        Rectangle {
                            visible: tab.editingCity
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            color: Theme.glassCard
                            border.color: Theme.borderFocus
                            border.width: 1
                            TextInput {
                                id: cityInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.text
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.textDark
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                clip: true
                                onAccepted: { WeatherForecastService.setCity(text); tab.editingCity = false }
                                Keys.onEscapePressed: function(e) { tab.editingCity = false; e.accepted = true }
                            }
                        }

                        Rectangle {
                            implicitWidth: unitLbl.implicitWidth + 16
                            implicitHeight: 26
                            radius: 13
                            color: unitMa.containsMouse ? Theme.glassCardHover : "transparent"
                            border.color: Theme.softBorder
                            border.width: 1
                            Text { id: unitLbl; anchors.centerIn: parent; text: tab.unitSym; color: Theme.textSub; font.family: Theme.fontMono; font.pixelSize: 11 }
                            MouseArea {
                                id: unitMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: WeatherForecastService.setUnit(WeatherForecastService.unit === "celsius" ? "fahrenheit" : "celsius")
                            }
                        }

                        Rectangle {
                            implicitWidth: 28
                            implicitHeight: 26
                            radius: 13
                            color: refMa.containsMouse ? Theme.glassCardHover : "transparent"
                            border.color: Theme.softBorder
                            border.width: 1
                            Text {
                                id: refIcon
                                anchors.centerIn: parent
                                text: "󰑓"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                                RotationAnimation on rotation {
                                    from: 0; to: 360; duration: 900
                                    loops: Animation.Infinite
                                    running: tab.visible && WeatherForecastService.loading
                                }
                            }
                            MouseArea {
                                id: refMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: WeatherForecastService.refresh(true)
                            }
                        }
                    }

                    // error / loading
                    Text {
                        visible: WeatherForecastService.errorText !== ""
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: WeatherForecastService.errorText
                        color: Theme.accentRed
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                    }
                    Text {
                        visible: !tab.cur && WeatherForecastService.errorText === ""
                        text: I18n.t("sidepanel.weather.loading")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 12
                    }

                    RowLayout {
                        visible: tab.cur !== null
                        Layout.fillWidth: true
                        spacing: 14

                        Text {
                            text: tab.cur ? WeatherForecastService.glyph(tab.cur.code, tab.cur.isDay) : ""
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 58
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text {
                                text: tab.cur ? tab.deg(tab.cur.temp) : ""
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 46
                                font.weight: Font.Bold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: tab.cur ? WeatherForecastService.describe(tab.cur.code) : ""
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 13
                                elide: Text.ElideRight
                            }
                        }
                    }

                    RowLayout {
                        visible: tab.cur !== null && tab.days.length > 0
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: tab.cur ? I18n.t("sidepanel.weather.feels_like", { value: tab.deg(tab.cur.feels) }) : ""
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                        }
                        Text {
                            text: tab.days.length > 0
                                ? ("↓ " + tab.deg(tab.days[0].min) + "   ↑ " + tab.deg(tab.days[0].max)) : ""
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }
                    }
                }
            }

            // ---------------------------------------------------------- metrics
            GridLayout {
                visible: tab.cur !== null
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 8
                rowSpacing: 8

                Tile {
                    icon: "󰖝"
                    label: I18n.t("sidepanel.weather.wind")
                    value: tab.cur ? tab.cur.windSpeed.toFixed(1) : ""
                    extra: I18n.t("sidepanel.weather.unit_ms")
                    arrowRotation: tab.cur ? tab.cur.windDir : -1
                }
                Tile {
                    icon: "󰖎"
                    label: I18n.t("sidepanel.weather.humidity")
                    value: tab.cur ? Math.round(tab.cur.humidity) + "%" : ""
                }
                Tile {
                    icon: "󰡴"
                    label: I18n.t("sidepanel.weather.pressure")
                    value: tab.cur ? Math.round(tab.cur.pressure) : ""
                    extra: I18n.t("sidepanel.weather.unit_hpa")
                }
                Tile {
                    icon: "󰖙"
                    label: I18n.t("sidepanel.weather.uv_index")
                    value: tab.days.length > 0 ? tab.days[0].uv.toFixed(1) : ""
                }
                Tile {
                    icon: "󰖜"
                    label: I18n.t("sidepanel.weather.sunrise")
                    value: tab.days.length > 0 ? tab.days[0].sunrise : ""
                }
                Tile {
                    icon: "󰖛"
                    label: I18n.t("sidepanel.weather.sunset")
                    value: tab.days.length > 0 ? tab.days[0].sunset : ""
                }
            }

            // ---------------------------------------------------------- hourly
            Text {
                visible: WeatherForecastService.hourly.length > 0
                text: I18n.t("sidepanel.weather.hourly")
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.bold: true
                font.capitalization: Font.AllUppercase
            }

            ListView {
                id: hourList
                visible: WeatherForecastService.hourly.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: 96
                orientation: ListView.Horizontal
                spacing: 6
                clip: true
                model: WeatherForecastService.hourly
                boundsBehavior: Flickable.StopAtBounds

                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: 56
                    height: hourList.height
                    radius: Theme.radiusMd
                    color: index === 0 ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18) : Theme.glassCard
                    border.color: index === 0 ? Theme.accent : Theme.softBorder
                    border.width: 1

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 3
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: index === 0 ? I18n.t("sidepanel.weather.now") : modelData.hourLabel
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: WeatherForecastService.glyph(modelData.code, modelData.isDay)
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 20
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: tab.deg(modelData.temp)
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "󰖌 " + Math.round(modelData.precip) + "%"
                            color: modelData.precip >= 40 ? Theme.accentSapphire : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                        }
                    }
                }
            }

            // ---------------------------------------------------------- daily
            Text {
                visible: tab.days.length > 0
                text: I18n.t("sidepanel.weather.daily")
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.bold: true
                font.capitalization: Font.AllUppercase
            }

            Rectangle {
                visible: tab.days.length > 0
                Layout.fillWidth: true
                implicitHeight: dailyCol.implicitHeight + 16
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                ColumnLayout {
                    id: dailyCol
                    x: 12; y: 8
                    width: parent.width - 24
                    spacing: 2

                    Repeater {
                        model: tab.days
                        delegate: RowLayout {
                            id: drow
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            spacing: 8

                            Text {
                                Layout.preferredWidth: 52
                                text: tab.dayName(drow.modelData.date, drow.index)
                                color: drow.index === 0 ? Theme.accent : Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: drow.index === 0
                                font.capitalization: Font.Capitalize
                            }
                            Text {
                                text: WeatherForecastService.glyph(drow.modelData.code, true)
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 17
                            }
                            Text {
                                Layout.preferredWidth: 34
                                text: drow.modelData.precip > 0 ? Math.round(drow.modelData.precip) + "%" : ""
                                color: Theme.accentSapphire
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                            Text {
                                Layout.preferredWidth: 30
                                horizontalAlignment: Text.AlignRight
                                text: tab.deg(drow.modelData.min)
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                            Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 6
                                Rectangle {
                                    anchors.fill: parent
                                    radius: 3
                                    color: Theme.softBorder
                                }
                                Rectangle {
                                    readonly property real span: Math.max(1, tab.rangeMax - tab.rangeMin)
                                    x: parent.width * (drow.modelData.min - tab.rangeMin) / span
                                    width: Math.max(6, parent.width * (drow.modelData.max - drow.modelData.min) / span)
                                    height: parent.height
                                    radius: 3
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0.0; color: Theme.accent }
                                        GradientStop { position: 1.0; color: Theme.accentSecondary }
                                    }
                                }
                            }
                            Text {
                                Layout.preferredWidth: 30
                                text: tab.deg(drow.modelData.max)
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: true
                            }
                        }
                    }
                }
            }

            Item { Layout.preferredHeight: 4 }
        }
    }
}
