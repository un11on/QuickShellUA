pragma Singleton
import QtQuick
import ".."

QtObject {
    id: root

    readonly property int apiVersion: 1

    // Adding a built-in widget only requires one descriptor and one component.
    readonly property var definitions: [
        {
            id: "clock",
            name: I18n.t("widgets.widgetregistry.clock"),
            description: I18n.t("widgets.widgetregistry.digital_time_date_and_day_of_the_week"),
            category: "Productivity",
            icon: "󰥔",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/ClockWidget.qml"),
            minWidth: 180, minHeight: 90,
            defaultWidth: 300, defaultHeight: 150,
            resizable: true,
            multiple: true,
            defaults: {
                use24Hour: true,
                showSeconds: true,
                showDate: true,
                dateFormat: "long",
                transparent: false
            },
            settings: [
                { key: "use24Hour", type: "bool", label: I18n.t("widgets.widgetregistry.24_hour_format") },
                { key: "showSeconds", type: "bool", label: I18n.t("widgets.widgetregistry.show_seconds") },
                { key: "showDate", type: "bool", label: I18n.t("widgets.widgetregistry.show_date") },
                { key: "dateFormat", type: "choice", label: I18n.t("widgets.widgetregistry.date_format"), options: ["long", "short", "iso"] },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "calendar",
            name: I18n.t("dashboardmenu.calendar"),
            description: I18n.t("widgets.widgetregistry.monthly_calendar_with_navigation"),
            category: "Productivity",
            icon: "󰃭",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/CalendarWidget.qml"),
            minWidth: 300, minHeight: 280,
            defaultWidth: 380, defaultHeight: 360,
            resizable: true,
            multiple: true,
            defaults: {
                weekStartsMonday: true,
                showOutsideDays: true,
                transparent: false
            },
            settings: [
                { key: "weekStartsMonday", type: "bool", label: I18n.t("widgets.widgetregistry.week_starts_on_monday") },
                { key: "showOutsideDays", type: "bool", label: I18n.t("widgets.widgetregistry.show_adjacent_month_days") },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "weather",
            name: I18n.t("widgets.widgetregistry.weather"),
            description: I18n.t("widgets.widgetregistry.current_weather_via_open_meteo_without_an_ap"),
            category: "Weather",
            icon: "󰖐",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/WeatherWidget.qml"),
            minWidth: 240, minHeight: 140,
            defaultWidth: 340, defaultHeight: 200,
            resizable: true,
            multiple: true,
            defaults: {
                locationMode: "city",
                city: "",
                latitude: "",
                longitude: "",
                temperatureUnit: "celsius",
                transparent: false
            },
            settings: [
                { key: "locationMode", type: "choice", label: I18n.t("widgets.widgetregistry.location_mode"), options: ["city", "coordinates"] },
                { key: "city", type: "string", label: I18n.t("widgets.widgetregistry.city") },
                { key: "latitude", type: "string", label: I18n.t("widgets.widgetregistry.latitude") },
                { key: "longitude", type: "string", label: I18n.t("widgets.widgetregistry.longitude") },
                { key: "temperatureUnit", type: "choice", label: I18n.t("widgets.widgetregistry.units"), options: ["celsius", "fahrenheit"] },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "system-monitor",
            name: I18n.t("widgets.widgetregistry.system_monitor"),
            description: I18n.t("widgets.widgetregistry.cpu_gpu_and_ram"),
            category: "System",
            icon: "󰍛",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/SystemMonitorWidget.qml"),
            minWidth: 260, minHeight: 180,
            defaultWidth: 360, defaultHeight: 260,
            resizable: true,
            multiple: true,
            defaults: {
                showCpu: true,
                showRam: true,
                showGpu: true,
                transparent: false
            },
            settings: [
                { key: "showCpu", type: "bool", label: "CPU" },
                { key: "showRam", type: "bool", label: "RAM" },
                { key: "showGpu", type: "bool", label: "GPU" },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "network-monitor",
            name: I18n.t("widgets.widgetregistry.network_monitor"),
            description: I18n.t("widgets.widgetregistry.network_speed_ip_address_interface_and_vpn"),
            category: "System",
            icon: "󰈀",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/NetworkMonitorWidget.qml"),
            minWidth: 240, minHeight: 200,
            defaultWidth: 320, defaultHeight: 300,
            resizable: true,
            multiple: false,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "battery",
            name: I18n.t("widgets.widgetregistry.battery_power"),
            description: I18n.t("widgets.widgetregistry.battery_charge_charging_status_and_power"),
            category: "System",
            icon: "󰂄",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/BatteryWidget.qml"),
            minWidth: 220, minHeight: 180,
            defaultWidth: 300, defaultHeight: 280,
            resizable: true,
            multiple: false,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "storage-monitor",
            name: I18n.t("widgets.widgetregistry.disk_monitor"),
            description: I18n.t("widgets.widgetregistry.disk_usage_and_free_space"),
            category: "System",
            icon: "󰋊",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/StorageMonitorWidget.qml"),
            minWidth: 240, minHeight: 180,
            defaultWidth: 320, defaultHeight: 300,
            resizable: true,
            multiple: false,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "system-uptime",
            name: I18n.t("widgets.widgetregistry.system_uptime"),
            description: I18n.t("widgets.widgetregistry.system_uptime_boot_date_and_current_time"),
            category: "System",
            icon: "󰔛",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/SystemUptimeWidget.qml"),
            minWidth: 200, minHeight: 150,
            defaultWidth: 300, defaultHeight: 220,
            resizable: true,
            multiple: false,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "workspace-overview",
            name: I18n.t("settings.panelconstructor.workspaces"),
            description: I18n.t("widgets.widgetregistry.overview_and_switching_of_hyprland_workspace"),
            category: "System",
            icon: "󰍹",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/WorkspaceOverviewWidget.qml"),
            minWidth: 200, minHeight: 140,
            defaultWidth: 340, defaultHeight: 220,
            resizable: true,
            multiple: false,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "pomodoro",
            name: I18n.t("widgets.widgetregistry.pomodoro"),
            description: I18n.t("widgets.widgetregistry.work_rest_timer_with_session_tracking"),
            category: "Productivity",
            icon: "󰔟",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/PomodoroWidget.qml"),
            minWidth: 200, minHeight: 240,
            defaultWidth: 280, defaultHeight: 340,
            resizable: true,
            multiple: true,
            defaults: {
                workMinutes: 25,
                breakMinutes: 5,
                longBreakMinutes: 15,
                sessionsBeforeLong: 4,
                transparent: false
            },
            settings: [
                { key: "workMinutes", type: "string", label: I18n.t("widgets.widgetregistry.work_min") },
                { key: "breakMinutes", type: "string", label: I18n.t("widgets.widgetregistry.break_duration_min") },
                { key: "longBreakMinutes", type: "string", label: I18n.t("widgets.widgetregistry.long_break_min") },
                { key: "sessionsBeforeLong", type: "string", label: I18n.t("widgets.widgetregistry.sessions_before_long_break") },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "quick-notes",
            name: I18n.t("widgets.widgetregistry.notes"),
            description: I18n.t("widgets.widgetregistry.quick_notes_with_autosave"),
            category: "Productivity",
            icon: "󰏪",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/QuickNotesWidget.qml"),
            minWidth: 200, minHeight: 160,
            defaultWidth: 300, defaultHeight: 280,
            resizable: true,
            multiple: true,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "tasks",
            name: I18n.t("widgets.widgetregistry.tasks"),
            description: I18n.t("widgets.widgetregistry.task_list_with_priorities_and_persistence"),
            category: "Productivity",
            icon: "󰄬",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/TasksWidget.qml"),
            minWidth: 220, minHeight: 200,
            defaultWidth: 320, defaultHeight: 360,
            resizable: true,
            multiple: true,
            defaults: {
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "audio-visualizer-v2",
            name: I18n.t("widgets.widgetregistry.audio_visualizer_v2"),
            description: I18n.t("widgets.widgetregistry.audio_visualizer_v2_desc"),
            category: "Media",
            icon: "󰺢",
            version: "2.0.0",
            component: Qt.resolvedUrl("widgets/AudioVisualizerV2Widget.qml"),
            minWidth: 160, minHeight: 56,
            defaultWidth: 320, defaultHeight: 96,
            resizable: true,
            multiple: true,
            defaults: {
                style: "wave",
                showTrackInfo: false,
                transparent: false,
                hideWhenIdle: false
            },
            settings: [
                {
                    key: "style", type: "choice", label: I18n.t("settings.notificationspage.style"),
                    options: ["bars", "mirror", "wave"],
                    optionLabels: [
                        I18n.t("settings.mediaplayerpage.visualizer_style_bars"),
                        I18n.t("settings.mediaplayerpage.visualizer_style_mirror"),
                        I18n.t("settings.mediaplayerpage.visualizer_style_wave")
                    ]
                },
                { key: "showTrackInfo", type: "bool", label: I18n.t("widgets.widgetregistry.show_track_info") },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") },
                { key: "hideWhenIdle", type: "bool", label: I18n.t("widgets.widgetregistry.hide_when_idle") }
            ]
        },
        {
            id: "audio-visualizer",
            name: I18n.t("widgets.widgetregistry.audio_visualizer"),
            description: I18n.t("widgets.widgetregistry.real_audio_signal_visualization_via_cava"),
            category: "Productivity",
            icon: "󰎆",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/AudioVisualizerWidget.qml"),
            minWidth: 200, minHeight: 140,
            defaultWidth: 360, defaultHeight: 220,
            resizable: true,
            multiple: true,
            defaults: {
                animEnabled: true,
                barCount: 24,
                transparent: false
            },
            settings: [
                { key: "animEnabled", type: "bool", label: I18n.t("widgets.widgetregistry.animation") },
                { key: "barCount", type: "string", label: I18n.t("widgets.widgetregistry.number_of_bars") },
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "quick-launcher",
            name: I18n.t("widgets.widgetregistry.quick_launcher"),
            description: I18n.t("widgets.widgetregistry.app_launcher_with_search_and_favorites"),
            category: "Productivity",
            icon: "󰀻",
            version: "1.0.0",
            component: Qt.resolvedUrl("widgets/QuickLauncherWidget.qml"),
            minWidth: 220, minHeight: 200,
            defaultWidth: 300, defaultHeight: 380,
            resizable: true,
            multiple: false,
            defaults: {
                favorites: [],
                transparent: false
            },
            settings: [
                { key: "transparent", type: "bool", label: I18n.t("widgets.widgetregistry.transparent_background") }
            ]
        },
        {
            id: "lyrics",
            name: I18n.t("widgets.widgetregistry.lyrics_2_0"),
            description: I18n.t("widgets.widgetregistry.synchronized_and_plain_lyrics_with_six_style"),
            category: "Media",
            icon: "󰝚",
            version: "2.0.0",
            component: Qt.resolvedUrl("widgets/LyricsWidget.qml"),
            minWidth: 240, minHeight: 140,
            defaultWidth: 420, defaultHeight: 240,
            resizable: true,
            multiple: true,
            frameless: true,
            defaults: {
                style: "minimal",
                fontFamily: "Open Sans",
                fontSize: 18,
                textColor: "",
                activeColor: "",
                bgOpacity: 0.72,
                radius: 18,
                visibleLines: 5,
                align: "center",
                animationSpeed: 1.0,
                showCover: true,
                showTitle: true,
                showArtist: true,
                autoScroll: true,
                syncMode: "auto"
            },
            settings: [
                {
                    key: "style", type: "choice", label: I18n.t("settings.notificationspage.style"),
                    options: ["minimal", "karaoke", "immersive", "classic", "wave", "bigtype"],
                    optionLabels: ["Minimal", "Karaoke", "Immersive", "Classic Scroll", "Wave", "Big Type"]
                },
                {
                    key: "fontFamily", type: "choice", label: I18n.t("widgets.widgetregistry.font"),
                    options: ["Open Sans", "JetBrainsMono Nerd Font", "Noto Sans", "DejaVu Sans",
                              "Liberation Sans", "Ubuntu", "Cantarell", "Fira Sans"],
                    optionLabels: ["Open Sans", "JetBrains Mono Nerd", "Noto Sans", "DejaVu Sans",
                                   "Liberation Sans", "Ubuntu", "Cantarell", "Fira Sans"]
                },
                { key: "fontSize", type: "number", label: I18n.t("widgets.widgetregistry.font_size"), min: 10, max: 48, step: 1, suffix: "px" },
                { key: "textColor", type: "color", label: I18n.t("widgets.widgetregistry.text_color_empty_from_theme") },
                { key: "activeColor", type: "color", label: I18n.t("widgets.widgetregistry.active_color_empty_from_theme") },
                { key: "bgOpacity", type: "number", label: I18n.t("widgets.widgetregistry.background_opacity"), min: 0, max: 1, step: 0.05 },
                { key: "radius", type: "number", label: I18n.t("widgets.widgetregistry.corner_radius"), min: 0, max: 40, step: 1, suffix: "px" },
                { key: "visibleLines", type: "number", label: I18n.t("widgets.widgetregistry.visible_lines"), min: 1, max: 12, step: 1 },
                {
                    key: "align", type: "choice", label: I18n.t("settings.mediaplayerpage.alignment"),
                    options: ["left", "center", "right"],
                    optionLabels: [I18n.t("settings.mediaplayerpage.left"), I18n.t("settings.mediaplayerpage.center"), I18n.t("widgets.widgetregistry.right")]
                },
                { key: "animationSpeed", type: "number", label: I18n.t("widgets.widgetregistry.animation_speed"), min: 0.25, max: 3, step: 0.05, suffix: "×" },
                { key: "showCover", type: "bool", label: I18n.t("widgets.widgetregistry.show_cover") },
                { key: "showTitle", type: "bool", label: I18n.t("widgets.widgetregistry.show_title") },
                { key: "showArtist", type: "bool", label: I18n.t("widgets.widgetregistry.show_artist") },
                { key: "autoScroll", type: "bool", label: I18n.t("widgets.widgetregistry.auto_scroll_plain_lyrics") },
                {
                    key: "syncMode", type: "choice", label: I18n.t("widgets.widgetregistry.text_mode"),
                    options: ["auto", "synced", "plain"],
                    optionLabels: [I18n.t("widgets.widgetregistry.auto_by_timestamps"), I18n.t("widgets.widgetregistry.synchronized"), I18n.t("widgets.widgetregistry.plain_text")]
                }
            ]
        }
    ]

    function get(widgetId) {
        for (var i = 0; i < root.definitions.length; ++i) {
            if (root.definitions[i].id === widgetId)
                return root.definitions[i]
        }
        return null
    }

    function cloneDefaults(widgetId) {
        var definition = root.get(widgetId)
        return definition ? JSON.parse(JSON.stringify(definition.defaults || {})) : ({})
    }

    readonly property var categoryLabelKeys: ({
        "All": "widgets.widgetregistry.category_all",
        "Productivity": "widgets.widgetregistry.category_productivity",
        "Weather": "widgets.widgetregistry.category_weather",
        "System": "widgets.widgetregistry.category_system",
        "Media": "widgets.widgetregistry.category_media"
    })

    function categoryLabel(category) {
        var key = root.categoryLabelKeys[String(category || "")]
        return key ? I18n.t(key) : String(category || "")
    }

    function categories() {
        var result = ["All"]
        for (var i = 0; i < root.definitions.length; ++i) {
            var category = root.definitions[i].category
            if (result.indexOf(category) < 0)
                result.push(category)
        }
        return result
    }

    function categoryOptions() {
        var keys = root.categories()
        var result = []
        for (var i = 0; i < keys.length; ++i)
            result.push({ key: keys[i], label: root.categoryLabel(keys[i]) })
        return result
    }

    function categoryIndex(category) {
        var keys = root.categories()
        var idx = keys.indexOf(String(category || "All"))
        return idx >= 0 ? idx : 0
    }
}
