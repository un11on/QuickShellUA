pragma Singleton
import QtQuick
import ".."

// DashboardRegistry — catalog of cards available to the main Dashboard.
// Card state (order, size, visibility) lives in Config.Dashboard.items.
QtObject {
    id: root

    readonly property var definitions: [
        {
            id: "system",
            name: I18n.t("dashboard.card_system"),
            description: I18n.t("dashboard.card_system_desc"),
            icon: "󰍛",
            tone: "accent",
            component: Qt.resolvedUrl("cards/SystemCard.qml")
        },
        {
            id: "media",
            name: I18n.t("dashboard.card_media"),
            description: I18n.t("dashboard.card_media_desc"),
            icon: "󰎆",
            tone: "secondary",
            component: Qt.resolvedUrl("cards/MediaCard.qml")
        },
        {
            id: "calendar",
            name: I18n.t("dashboard.card_calendar"),
            description: I18n.t("dashboard.card_calendar_desc"),
            icon: "󰃭",
            tone: "teal",
            component: Qt.resolvedUrl("cards/CalendarCard.qml")
        },
        {
            id: "tasks",
            name: I18n.t("dashboard.card_tasks"),
            description: I18n.t("dashboard.card_tasks_desc"),
            icon: "󰄬",
            tone: "green",
            component: Qt.resolvedUrl("cards/TasksCard.qml")
        },
        {
            id: "weather",
            name: I18n.t("dashboard.card_weather"),
            description: I18n.t("dashboard.card_weather_desc"),
            icon: "󰖐",
            tone: "sapphire",
            component: Qt.resolvedUrl("cards/WeatherCard.qml")
        },
        {
            id: "network",
            name: I18n.t("dashboard.card_network"),
            description: I18n.t("dashboard.card_network_desc"),
            icon: "󰈀",
            tone: "sapphire",
            component: Qt.resolvedUrl("cards/NetworkCard.qml")
        },
        {
            id: "storage",
            name: I18n.t("dashboard.card_storage"),
            description: I18n.t("dashboard.card_storage_desc"),
            icon: "󰋊",
            tone: "peach",
            component: Qt.resolvedUrl("cards/StorageCard.qml")
        },
        {
            id: "system-info",
            name: I18n.t("dashboard.card_system_info"),
            description: I18n.t("dashboard.card_system_info_desc"),
            icon: "󰋗",
            tone: "yellow",
            component: Qt.resolvedUrl("cards/SystemInfoCard.qml")
        },
        {
            id: "battery",
            name: I18n.t("dashboard.card_battery"),
            description: I18n.t("dashboard.card_battery_desc"),
            icon: "󰂄",
            tone: "green",
            component: Qt.resolvedUrl("cards/BatteryCard.qml")
        }
    ]

    function get(id) {
        var list = root.definitions
        for (var i = 0; i < list.length; ++i) {
            if (list[i].id === id)
                return list[i]
        }
        return null
    }
}
