import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."

Item {
    id: root

    property bool active: false
    property var envInfo: ({ native: "", aur: "", flatpak: false, pkexec: false, distro: "Linux" })
    property var updatesList: []
    property var searchResults: []
    property bool checkingUpdates: false
    property bool searching: false
    property bool busy: false
    property bool showLog: false
    property int subView: 0 // 0 = Оновлення, 1 = Програми (Discover-каталог)
    property string discoverMode: "featured" // "featured" | "installed"
    property string rawLogText: ""
    readonly property string logText: root.localizeLog(root.rawLogText)
    property bool pythonChecked: false
    property bool pythonAvailable: false
    property string statusBannerKey: ""

    function localizeLog(text) {
        var source = String(text || "")
        var marker = "@@QSUA_I18N@@"
        var out = ""
        var pos = 0
        while (pos < source.length) {
            var start = source.indexOf(marker, pos)
            if (start < 0) { out += source.substring(pos); break }
            var end = source.indexOf("@@", start + marker.length)
            if (end < 0) { out += source.substring(pos); break }
            out += source.substring(pos, start)
            var payload = source.substring(start + marker.length, end)
            try {
                var info = JSON.parse(payload)
                out += I18n.t(String(info.key || ""), info.params || ({}))
            } catch (e) {
                out += payload
            }
            pos = end + 2
        }
        return out
    }

    function versionText(value) {
        var v = String(value || "")
        if (v === "__qsua_installed__")
            return I18n.t("system.packagemanagertab.version_installed")
        if (v === "__qsua_update__")
            return I18n.t("system.packagemanagertab.version_update")
        return v
    }
    property var statusBannerParams: ({})
    readonly property string statusBanner: statusBannerKey === ""
        ? "" : I18n.t(statusBannerKey, statusBannerParams)
    readonly property var _categoryLabelKeys: ({
        "Інтернет": "system.packagemanagertab.internet",
        "Спілкування": "system.packagemanagertab.communication",
        "Медіа": "system.packagemanagertab.media",
        "Графіка": "system.packagemanagertab.graphics",
        "Офіс": "system.packagemanagertab.office",
        "Розробка": "system.packagemanagertab.development",
        "Утиліти": "system.packagemanagertab.utilities",
        "Система": "settingssidebar.system"
    })
    function categoryLabel(category) {
        var key = root._categoryLabelKeys[String(category || "")]
        return key ? I18n.t(key) : String(category || "")
    }
    readonly property var _descriptionLabelKeys: ({
        "Швидкий та приватний веб-браузер з відкритим кодом": "system.packagemanagertab.desc_01",
        "Веб-браузер на базі Chromium": "system.packagemanagertab.desc_02",
        "Зручний поштовий клієнт та календар": "system.packagemanagertab.desc_03",
        "Зручний BitTorrent-клієнт без реклами": "system.packagemanagertab.desc_04",
        "Швидкий FTP / SFTP клієнт для роботи з файлами": "system.packagemanagertab.desc_05",
        "Швидкий месенджер для ПК": "system.packagemanagertab.desc_06",
        "Голосовий та текстовий чат для спільнот": "system.packagemanagertab.desc_07",
        "Універсальний медіаплеєр для будь-яких форматів": "system.packagemanagertab.desc_08",
        "Легкий та потужний відеоплеєр": "system.packagemanagertab.desc_09",
        "Запис екрану та стрімінг": "system.packagemanagertab.desc_10",
        "Зручний нелінійний відеоредактор": "system.packagemanagertab.desc_11",
        "Редактор аудіо та запис звуку": "system.packagemanagertab.desc_12",
        "Конвертер відео у сучасні формати": "system.packagemanagertab.desc_13",
        "Потужний редактор зображень та фото": "system.packagemanagertab.desc_14",
        "Професійна програма для цифрового малювання": "system.packagemanagertab.desc_15",
        "Професійний векторний графічний редактор": "system.packagemanagertab.desc_16",
        "3D-моделювання, анімація та рендеринг": "system.packagemanagertab.desc_17",
        "Обробка RAW-фотографій (аналог Lightroom)": "system.packagemanagertab.desc_18",
        "Повноцінний офісний пакет (текст, таблиці, презентації)": "system.packagemanagertab.desc_19",
        "База знань та нотатки у форматі Markdown": "system.packagemanagertab.desc_20",
        "Швидкий сучасний текстовий редактор": "system.packagemanagertab.desc_21",
        "Швидкий GPU-прискорений емулятор терміналу": "system.packagemanagertab.desc_22",
        "Надшвидкий сучасний редактор коду": "system.packagemanagertab.desc_23",
        "Безпечний менеджер паролів": "system.packagemanagertab.desc_24",
        "Локальний офлайн-менеджер паролів": "system.packagemanagertab.desc_25",
        "Зручні скріншоти з анотаціями": "system.packagemanagertab.desc_26",
        "Клієнт віддаленого робочого столу (RDP / VNC / SSH)": "system.packagemanagertab.desc_27",
        "Стильний монітор ресурсів системи": "system.packagemanagertab.desc_28",
        "Резервні копії та знімки стану системи": "system.packagemanagertab.desc_29",
        "Графічний редактор розділів дисків": "system.packagemanagertab.desc_30",
        "Ігрова платформа та магазин ігор": "system.packagemanagertab.desc_31",
        "Запуск ігор з Wine, Proton та емуляторів": "system.packagemanagertab.desc_32",
        "Популярний редактор коду від Microsoft": "system.packagemanagertab.desc_33",
        "Веб-браузер Google Chrome": "system.packagemanagertab.desc_34",
        "Браузер Brave із вбудованим блокуванням реклами": "system.packagemanagertab.desc_35",
        "Стрімінг музики та подкастів": "system.packagemanagertab.desc_36",
        "Сучасний швидкий браузер на базі Firefox": "system.packagemanagertab.desc_37",
        "Покращений клієнт Discord з підтримкою Wayland": "system.packagemanagertab.desc_38",
        "Швидкий віддалений робочий стіл": "system.packagemanagertab.desc_39",
        "Офісний пакет з високою сумісністю з MS Office": "system.packagemanagertab.desc_40",
        "Програма": "system.packagemanagertab.desc_41",
        "Системний пакет": "system.packagemanagertab.desc_42",
        "Додаток Flatpak": "system.packagemanagertab.desc_43"
})
    function descriptionText(description) {
        var raw = String(description || "")
        var key = root._descriptionLabelKeys[raw]
        return key ? I18n.t(key) : raw
    }
    property string confirmActionKey: ""
    property var pendingAction: null
    property bool authPromptVisible: false
    property string _pendingStdin: ""
    property string updateFilterText: ""
    property string searchSourceFilter: "all"
    property string categoryFilter: "all"
    property bool hideInstalledFilter: false

    readonly property var filteredDiscoverResults: {
        var out = []
        var cat = root.categoryFilter
        var hideInst = root.hideInstalledFilter && root.discoverMode !== "installed"
        for (var i = 0; i < searchResults.length; i++) {
            var item = searchResults[i]
            if (hideInst && item.installed) continue
            if (cat !== "all") {
                var icat = String(item.category || "")
                if (icat !== cat) continue
            }
            out.push(item)
        }
        return out
    }

    readonly property var filteredUpdates: {
        var q = updateFilterText.trim().toLowerCase()
        if (!q) return updatesList
        var out = []
        for (var i = 0; i < updatesList.length; i++) {
            var item = updatesList[i]
            var n = String(item.name || "").toLowerCase()
            var s = String(item.source || "").toLowerCase()
            if (n.indexOf(q) !== -1 || s.indexOf(q) !== -1) out.push(item)
        }
        return out
    }

    readonly property string helperPath: Quickshell.shellDir + "/components/system/pkg_helper.py"

    function refreshAll() {
        if (!root.pythonAvailable) return
        detectProc.running = true
        checkUpdates()
    }

    function checkUpdates() {
        if (!root.pythonAvailable || checkingUpdates) return
        checkingUpdates = true
        updatesBuf = ""
        updatesProc.running = true
    }

    function runSearch(query) {
        if (!root.pythonAvailable || searching) return
        var q = (query || "").trim()
        if (q.length > 0 || root.discoverMode === "installed") {
            root.categoryFilter = "all"
        }
        var mode = (root.discoverMode === "installed") ? "installed" : (q.length > 0 ? "install" : "featured")
        searching = true
        searchBuf = ""
        searchProc.command = ["python3", root.helperPath, "search", q, root.searchSourceFilter, mode]
        searchProc.running = true
    }

    function bootstrap() {
        if (!root.pythonChecked) {
            if (!pythonCheckProc.running)
                pythonCheckProc.running = true
            return
        }
        if (!root.pythonAvailable) return
        if (!root.envInfo.native) {
            root.refreshAll()
            root.runSearch("")
        }
    }

    function executePkgAction(action, source, pkgName) {
        if (busy || !root.pythonAvailable) return
        confirmActionKey = ""
        if (source !== "flatpak" && !envInfo.polkitAgent) {
            pendingAction = { action: action, source: source, pkgName: pkgName }
            authPromptVisible = true
            passField.text = ""
            passField.forceActiveFocus()
            return
        }
        _startActionProcess(action, source, pkgName, null)
    }

    function submitAuthAndRun() {
        if (!pendingAction || passField.text.length === 0) return
        var p = pendingAction
        var pwd = passField.text
        passField.text = ""
        authPromptVisible = false
        pendingAction = null
        _startActionProcess(p.action, p.source, p.pkgName, pwd)
    }

    function _startActionProcess(action, source, pkgName, password) {
        if (!root.pythonAvailable) return
        busy = true
        showLog = true
        if (action === "upgrade-all") {
            root.statusBannerKey = "system.packagemanagertab.system_update"
            root.statusBannerParams = ({})
        } else {
            root.statusBannerKey = action === "install"
                ? "system.packagemanagertab.status_installing"
                : (action === "remove"
                    ? "system.packagemanagertab.status_removing"
                    : "system.packagemanagertab.status_updating")
            root.statusBannerParams = { package: pkgName }
        }
        rawLogText = ""
        if (password !== null) {
            root._pendingStdin = password
            actionProc.command = ["python3", root.helperPath, "--stdin-pass", "run", action, source, pkgName]
            actionProc.running = true
        } else {
            root._pendingStdin = ""
            actionProc.command = ["python3", root.helperPath, "run", action, source, pkgName]
            actionProc.running = true
        }
    }

    property string detectBuf: ""
    property string updatesBuf: ""
    property string searchBuf: ""

    onActiveChanged: {
        if (active)
            root.bootstrap()
    }

    Component.onCompleted: {
        if (active)
            root.bootstrap()
    }

    Process {
        id: pythonCheckProc
        command: ["sh", "-c", "command -v python3 >/dev/null 2>&1"]
        onExited: function(code) {
            root.pythonChecked = true
            root.pythonAvailable = code === 0
            if (root.active && root.pythonAvailable)
                root.bootstrap()
        }
    }

    Process {
        id: detectProc
        command: ["python3", root.helperPath, "detect"]
        stdout: SplitParser {
            onRead: data => { root.detectBuf += data + "\n" }
        }
        onExited: (code) => {
            if (code === 0 && root.detectBuf.trim().length > 0) {
                try { root.envInfo = JSON.parse(root.detectBuf) } catch (e) {}
            }
            root.detectBuf = ""
        }
    }

    Process {
        id: updatesProc
        command: ["python3", root.helperPath, "updates"]
        stdout: SplitParser {
            onRead: data => { root.updatesBuf += data + "\n" }
        }
        onExited: (code) => {
            root.checkingUpdates = false
            if (code === 0 && root.updatesBuf.trim().length > 0) {
                try { root.updatesList = JSON.parse(root.updatesBuf) } catch (e) { root.updatesList = [] }
            }
            root.updatesBuf = ""
        }
    }

    Process {
        id: searchProc
        stdout: SplitParser {
            onRead: data => { root.searchBuf += data + "\n" }
        }
        onExited: (code) => {
            root.searching = false
            if (code === 0 && root.searchBuf.trim().length > 0) {
                try { root.searchResults = JSON.parse(root.searchBuf) } catch (e) { root.searchResults = [] }
            }
            root.searchBuf = ""
        }
    }

    Process {
        id: actionProc
        stdinEnabled: true
        onStarted: {
            if (root._pendingStdin.length > 0) {
                actionProc.write(root._pendingStdin + "\n")
                root._pendingStdin = ""
            }
        }
        stdout: SplitParser {
            onRead: data => {
                root.rawLogText += data + "\n"
                logFlick.contentY = Math.max(0, logFlick.contentHeight - logFlick.height)
            }
        }
        onExited: (code) => {
            root._pendingStdin = ""
            root.busy = false
            if (code === 0) {
                root.statusBannerKey = "system.packagemanagertab.operation_completed_successfully"
                root.statusBannerParams = ({})
            } else {
                root.statusBannerKey = "system.packagemanagertab.finished_with_code_value"
                root.statusBannerParams = { code: code }
            }
            root.checkUpdates()
            root.runSearch(searchField.text)
        }
    }

    component PillButton: Rectangle {
        id: pbtn
        property string label: ""
        property bool primary: false
        property bool danger: false
        property bool enabledBtn: true
        signal clicked()

        implicitWidth: btnTxt.implicitWidth + 24
        implicitHeight: 32
        radius: Theme.radiusMd
        opacity: enabledBtn ? 1.0 : 0.45
        color: primary
            ? (pbtnMa.containsMouse && enabledBtn ? Theme.accentHover : Theme.accent)
            : (danger
               ? (pbtnMa.containsMouse && enabledBtn ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.28)
                                                     : Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14))
               : (pbtnMa.containsMouse && enabledBtn ? Theme.glassCardHover : Theme.glassCard))
        border.color: primary ? "transparent"
                    : (danger ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.45) : Theme.softBorder)
        border.width: primary ? 0 : 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }

        Text {
            id: btnTxt
            anchors.centerIn: parent
            text: pbtn.label
            color: pbtn.primary ? Theme.textDark : (pbtn.danger ? Theme.accentRed : Theme.text)
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: pbtn.primary ? Font.Bold : Font.DemiBold
        }

        MouseArea {
            id: pbtnMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: pbtn.enabledBtn ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (pbtn.enabledBtn) pbtn.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10
        visible: root.pythonAvailable

        // --- Верхняя карточка статуса и главных действий ---
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 56
            radius: Theme.radiusLg
            color: Theme.glassCard
            border.color: Theme.softBorder
            border.width: 1

            Rectangle {
                anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                anchors.leftMargin: parent.radius; anchors.rightMargin: parent.radius
                height: 1; color: Theme.topHighlight
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 14
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: {
                            var parts = []
                            if (root.envInfo.native) parts.push(root.envInfo.native)
                            if (root.envInfo.aur) parts.push(root.envInfo.aur)
                            if (root.envInfo.flatpak) parts.push("flatpak")
                            return (root.envInfo.distro || "Linux") + (parts.length ? (" · " + parts.join(" + ")) : "")
                        }
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Text {
                        text: root.checkingUpdates
                            ? I18n.t("system.packagemanagertab.checking_for_available_updates")
                            : (root.updatesList.length > 0
                               ? I18n.t("system.packagemanagertab.updates_available_value", {
                                     count: root.updatesList.length
                                 })
                               : I18n.t("system.packagemanagertab.all_packages_are_up_to_date"))
                        color: root.updatesList.length > 0 ? Theme.accent : Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                    }
                }

                // Переключатель: Оновлення / Програми
                Rectangle {
                    implicitWidth: subRow.implicitWidth + 6
                    implicitHeight: 32
                    radius: Theme.radiusMd
                    color: Theme.glassBg
                    border.color: Theme.softBorder
                    border.width: 1

                    Row {
                        id: subRow
                        anchors.centerIn: parent
                        spacing: 3
                        Repeater {
                            model: [I18n.t("system.packagemanagertab.refresh"), I18n.t("system.packagemanagertab.applications")]
                            delegate: Rectangle {
                                required property string modelData
                                required property int index
                                readonly property bool sel: root.subView === index
                                width: subLbl.implicitWidth + 20
                                height: 26
                                radius: Theme.radiusSm
                                color: sel ? Theme.glassCardActive : "transparent"
                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                Text {
                                    id: subLbl
                                    anchors.centerIn: parent
                                    text: modelData
                                    color: sel ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: sel ? Font.DemiBold : Font.Normal
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.subView !== index) {
                                            root.subView = index
                                            root.confirmActionKey = ""
                                            if (index === 1 && root.searchResults.length === 0) {
                                                root.runSearch(searchField.text)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                PillButton {
                    label: root.checkingUpdates ? I18n.t("system.packagemanagertab.checking") : I18n.t("system.packagemanagertab.check")
                    enabledBtn: !root.checkingUpdates && !root.busy
                    onClicked: root.checkUpdates()
                }

                PillButton {
                    label: root.busy ? I18n.t("system.packagemanagertab.running") : I18n.t("system.packagemanagertab.update_all")
                    primary: true
                    enabledBtn: !root.busy && root.updatesList.length > 0
                    onClicked: root.executePkgAction("upgrade-all", "native", "")
                }
            }
        }

        // --- Встроенный запрос пароля (когда нет графического Polkit-агента) ---
        Rectangle {
            visible: root.authPromptVisible
            Layout.fillWidth: true
            implicitHeight: 50
            radius: Theme.radiusLg
            color: Theme.glassCardActive
            border.color: Theme.accent
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 12
                spacing: 10

                Text {
                    text: I18n.t("system.packagemanagertab.administrator_password_sudo")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 32
                    radius: Theme.radiusMd
                    color: Theme.glassBg
                    border.color: passField.activeFocus ? Theme.accent : Theme.softBorder
                    border.width: 1

                    TextField {
                        id: passField
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        echoMode: TextInput.Password
                        placeholderText: I18n.t("system.packagemanagertab.enter_password")
                        placeholderTextColor: Theme.textMuted
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        background: Item {}
                        onAccepted: root.submitAuthAndRun()
                    }
                }

                PillButton {
                    label: I18n.t("palette.commandpalette.confirm")
                    primary: true
                    enabledBtn: passField.text.length > 0
                    onClicked: root.submitAuthAndRun()
                }

                PillButton {
                    label: I18n.t("wifimenu.cancel")
                    onClicked: {
                        passField.text = ""
                        root.authPromptVisible = false
                        root.pendingAction = null
                    }
                }
            }
        }

        // --- Вкладка 0: Список обновлений ---
        ColumnLayout {
            visible: root.subView === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            Rectangle {
                Layout.fillWidth: true
                height: 36
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: updateFilterField.activeFocus ? Theme.accent : Theme.softBorder
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    spacing: 8

                    TextField {
                        id: updateFilterField
                        Layout.fillWidth: true
                        placeholderText: I18n.t("system.packagemanagertab.filter_updates_by_name_or_source_pacman_aur")
                        placeholderTextColor: Theme.textMuted
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        background: Item {}
                        onTextChanged: root.updateFilterText = text
                    }

                    Text {
                        visible: updateFilterField.text.length > 0
                        text: "✕"
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -6
                            cursorShape: Qt.PointingHandCursor
                            onClicked: updateFilterField.text = ""
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    visible: root.filteredUpdates.length === 0 && !root.checkingUpdates
                    text: root.updatesList.length === 0
                        ? I18n.t("system.packagemanagertab.no_updates_the_system_is_up_to_date")
                        : I18n.t("system.packagemanagertab.no_updates_found_for_your_query")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                }

                ListView {
                    id: updatesView
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true
                    spacing: 6
                    model: root.filteredUpdates

                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    required property var modelData
                    readonly property string rowKey: "upd:" + modelData.source + ":" + modelData.name
                    readonly property bool confirmingPartial: root.confirmActionKey === rowKey

                    width: updatesView.width - 8
                    height: confirmingPartial ? 66 : 48
                    radius: Theme.radiusMd
                    color: Theme.glassBg
                    border.color: confirmingPartial ? Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.5) : Theme.softBorder
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 10
                        anchors.topMargin: 6
                        anchors.bottomMargin: 6
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            Text {
                                text: modelData.name
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            Text {
                                text: root.versionText(modelData.current) + " → " + root.versionText(modelData.new)
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                            }

                            Rectangle {
                                implicitWidth: srcLbl.implicitWidth + 12
                                implicitHeight: 20
                                radius: 6
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                Text {
                                    id: srcLbl
                                    anchors.centerIn: parent
                                    text: modelData.source === "native" ? (root.envInfo.native || "system") : modelData.source
                                    color: Theme.accent
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }

                            PillButton {
                                label: confirmingPartial ? I18n.t("palette.commandpalette.confirm") : I18n.t("wallpaperpicker.refresh")
                                enabledBtn: !root.busy
                                onClicked: {
                                    if (root.envInfo.native === "pacman" && modelData.source === "native" && !confirmingPartial) {
                                        root.confirmActionKey = rowKey
                                        return
                                    }
                                    root.executePkgAction("upgrade-one", modelData.source, modelData.name)
                                }
                            }
                        }

                        Text {
                            visible: confirmingPartial
                            text: I18n.t("system.packagemanagertab.warning_partial_updates_of_system_packages_o")
                            color: Theme.accentYellow
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }
                }
            }
        }

        // --- Вкладка 0: Список обновлений --- завершение
        }

        // --- Вкладка 1: Центр програм у стилі Discover (огляд, пошук, встановлення та видалення) ---
        ColumnLayout {
            visible: root.subView === 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    height: 36
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: searchField.activeFocus ? Theme.accent : Theme.softBorder
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 10
                        spacing: 6

                        TextField {
                            id: searchField
                            Layout.fillWidth: true
                            placeholderText: root.discoverMode === "installed"
                                ? I18n.t("system.packagemanagertab.filter_installed_applications")
                                : I18n.t("system.packagemanagertab.search_for_applications_in_repositories_aur")
                            placeholderTextColor: Theme.textMuted
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            background: Item {}
                            onAccepted: root.runSearch(text)
                            onTextChanged: {
                                if (root.discoverMode === "installed" && !root.searching) {
                                    root.runSearch(text)
                                } else if (text.trim().length === 0 && root.discoverMode === "featured") {
                                    root.runSearch("")
                                }
                            }
                        }

                        Text {
                            visible: searchField.text.length > 0
                            text: "✕"
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 13
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -6
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    searchField.text = ""
                                    root.runSearch("")
                                }
                            }
                        }
                    }
                }

                PillButton {
                    label: root.searching ? I18n.t("system.packagemanagertab.search") : I18n.t("system.packagemanagertab.find")
                    primary: true
                    enabledBtn: !root.searching && !root.busy
                    onClicked: root.runSearch(searchField.text)
                }
            }

            // Панель режимов (Популярні / Встановлені) + фильтр джерела
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: [
                        { key: "featured", label: I18n.t("system.packagemanagertab.popular") },
                        { key: "installed", label: I18n.t("system.packagemanagertab.installed") }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: root.discoverMode === modelData.key

                        implicitWidth: dmTxt.implicitWidth + 20
                        implicitHeight: 28
                        radius: Theme.radiusMd
                        color: sel ? Theme.accent : Theme.glassCard
                        border.color: sel ? "transparent" : Theme.softBorder
                        border.width: sel ? 0 : 1

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                        Text {
                            id: dmTxt
                            anchors.centerIn: parent
                            text: modelData.label
                            color: sel ? Theme.textDark : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: sel ? Font.Bold : Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.discoverMode !== modelData.key) {
                                    root.discoverMode = modelData.key
                                    root.confirmActionKey = ""
                                    if (modelData.key === "installed" && root.searchSourceFilter === "aur") {
                                        root.searchSourceFilter = "all"
                                    }
                                    root.runSearch(searchField.text)
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    width: 1
                    height: 18
                    color: Theme.softBorder
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                }

                Repeater {
                    model: {
                        var list = [
                            { key: "all", label: I18n.t("clipboard.clipboardmanager.all") },
                            { key: "native", label: root.envInfo.native || I18n.t("settingssidebar.system") }
                        ]
                        if (root.discoverMode === "featured" && root.envInfo.aur) {
                            list.push({ key: "aur", label: "AUR (" + root.envInfo.aur + ")" })
                        }
                        if (root.envInfo.flatpak) {
                            list.push({ key: "flatpak", label: "Flatpak" })
                        }
                        return list
                    }

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: root.searchSourceFilter === modelData.key

                        implicitWidth: srcFilterTxt.implicitWidth + 16
                        implicitHeight: 26
                        radius: Theme.radiusSm
                        color: sel
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            : (srcFilterMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                        border.color: sel ? Theme.accent : Theme.softBorder
                        border.width: 1

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                        Text {
                            id: srcFilterTxt
                            anchors.centerIn: parent
                            text: modelData.label
                            color: sel ? Theme.accent : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: sel ? Font.DemiBold : Font.Normal
                        }

                        MouseArea {
                            id: srcFilterMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.searchSourceFilter !== modelData.key) {
                                    root.searchSourceFilter = modelData.key
                                    root.runSearch(searchField.text)
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                // Быстрый фильтр: скрыть уже установленные
                Rectangle {
                    visible: root.discoverMode !== "installed"
                    implicitWidth: notInstTxt.implicitWidth + 16
                    implicitHeight: 26
                    radius: Theme.radiusSm
                    color: root.hideInstalledFilter
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                        : (notInstMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                    border.color: root.hideInstalledFilter ? Theme.accent : Theme.softBorder
                    border.width: 1

                    Text {
                        id: notInstTxt
                        anchors.centerIn: parent
                        text: I18n.t("system.packagemanagertab.not_installed")
                        color: root.hideInstalledFilter ? Theme.accent : Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: root.hideInstalledFilter ? Font.DemiBold : Font.Normal
                    }

                    MouseArea {
                        id: notInstMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.hideInstalledFilter = !root.hideInstalledFilter
                    }
                }
            }

            // Полоса категорий как в KDE Discover
            Flickable {
                visible: root.discoverMode === "featured" && searchField.text.trim().length === 0
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                clip: true
                contentWidth: catRow.implicitWidth
                contentHeight: 28

                Row {
                    id: catRow
                    spacing: 6

                    Repeater {
                        model: [
                            { key: "all", label: I18n.t("system.packagemanagertab.all_categories") },
                            { key: "Інтернет", label: I18n.t("system.packagemanagertab.internet") },
                            { key: "Спілкування", label: I18n.t("system.packagemanagertab.communication") },
                            { key: "Медіа", label: I18n.t("system.packagemanagertab.media") },
                            { key: "Графіка", label: I18n.t("system.packagemanagertab.graphics") },
                            { key: "Офіс", label: I18n.t("system.packagemanagertab.office") },
                            { key: "Розробка", label: I18n.t("system.packagemanagertab.development") },
                            { key: "Утиліти", label: I18n.t("system.packagemanagertab.utilities") },
                            { key: "Система", label: I18n.t("settingssidebar.system") }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool sel: root.categoryFilter === modelData.key

                            implicitWidth: catLbl.implicitWidth + 16
                            implicitHeight: 26
                            radius: Theme.radiusRound
                            color: sel
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2)
                                : (catMa.containsMouse ? Theme.glassCardHover : Theme.glassBg)
                            border.color: sel ? Theme.accent : Theme.softBorder
                            border.width: 1

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                id: catLbl
                                anchors.centerIn: parent
                                text: modelData.label
                                color: sel ? Theme.accent : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: sel ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                id: catMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.categoryFilter = modelData.key
                            }
                        }
                    }
                }
            }

            // 2-колоночная сетка карточек в стиле Discover
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    visible: root.filteredDiscoverResults.length === 0 && !root.searching
                    text: I18n.t("wallpaperpicker.nothing_found")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                }

                GridView {
                    id: discoverGrid
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true
                    cellWidth: Math.max(260, Math.floor((width - 10) / 2))
                    cellHeight: 116
                    model: root.filteredDiscoverResults

                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Item {
                        required property var modelData
                        readonly property string rmKey: "rm:" + modelData.source + ":" + modelData.name
                        readonly property bool confirmingRemove: root.confirmActionKey === rmKey

                        width: discoverGrid.cellWidth
                        height: discoverGrid.cellHeight

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 4
                            radius: Theme.radiusMd
                            color: cardMa.containsMouse ? Theme.glassCardHover : Theme.glassBg
                            border.color: cardMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)
                                : Theme.softBorder
                            border.width: 1

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                            MouseArea {
                                id: cardMa
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.NoButton
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 11
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    // Иконка приложения (из темы иконок системы, с fallback на букву)
                                    Rectangle {
                                        width: 34
                                        height: 34
                                        radius: Theme.radiusSm
                                        color: appIconImg.visible ? "transparent" : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                        border.color: appIconImg.visible ? "transparent" : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.32)
                                        border.width: appIconImg.visible ? 0 : 1

                                        Image {
                                            id: appIconImg
                                            anchors.centerIn: parent
                                            width: 28
                                            height: 28
                                            sourceSize.width: 28
                                            sourceSize.height: 28
                                            smooth: true
                                            source: {
                                                var raw = String(modelData.icon || modelData.name || "")
                                                if (!raw) return ""
                                                var p = Quickshell.iconPath(raw, true)
                                                if (!p) {
                                                    var cand = raw.toLowerCase()
                                                    p = Quickshell.iconPath(cand, true)
                                                    if (!p && cand.indexOf("-bin") !== -1) p = Quickshell.iconPath(cand.replace("-bin", ""), true)
                                                    if (!p && cand.indexOf("-desktop") !== -1) p = Quickshell.iconPath(cand.replace("-desktop", ""), true)
                                                    if (!p && cand.indexOf("-fresh") !== -1) p = Quickshell.iconPath(cand.replace("-fresh", ""), true)
                                                }
                                                return p || ""
                                            }
                                            visible: status === Image.Ready
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: !appIconImg.visible
                                            text: (modelData.name || "?").charAt(0).toUpperCase()
                                            color: Theme.accent
                                            font.family: Theme.fontUi
                                            font.pixelSize: 15
                                            font.weight: Font.Bold
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: modelData.name
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: 13
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }

                                            Rectangle {
                                                implicitWidth: sSrcLbl.implicitWidth + 10
                                                implicitHeight: 18
                                                radius: 5
                                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                                Text {
                                                    id: sSrcLbl
                                                    anchors.centerIn: parent
                                                    text: modelData.source === "native" ? (root.envInfo.native || "system") : modelData.source
                                                    color: Theme.accent
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: 9
                                                    font.weight: Font.DemiBold
                                                }
                                            }
                                        }

                                        Text {
                                            text: root.descriptionText(modelData.description) || I18n.t("system.cpumanagertab.package_4")
                                            color: Theme.textSub
                                            font.family: Theme.fontUi
                                            font.pixelSize: 11
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }
                                }

                                Item { Layout.fillHeight: true }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: (modelData.category ? (root.categoryLabel(modelData.category) + (modelData.version ? " · " : "")) : "") + (modelData.version || "")
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: 10
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    PillButton {
                                        visible: !modelData.installed
                                        label: I18n.t("system.packagemanagertab.install")
                                        primary: true
                                        enabledBtn: !root.busy
                                        onClicked: root.executePkgAction("install", modelData.source, modelData.name)
                                    }

                                    PillButton {
                                        visible: modelData.installed
                                        label: confirmingRemove ? I18n.t("system.packagemanagertab.confirm") : I18n.t("clipboard.clipboardmanager.delete")
                                        danger: true
                                        enabledBtn: !root.busy
                                        onClicked: {
                                            if (!confirmingRemove) {
                                                root.confirmActionKey = rmKey
                                                return
                                            }
                                            root.executePkgAction("remove", modelData.source, modelData.name)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // --- Встроенный живой лог операции (без терминала) ---
        Rectangle {
            visible: root.showLog
            Layout.fillWidth: true
            Layout.preferredHeight: 150
            radius: Theme.radiusLg
            color: Theme.glassPopupSolid
            border.color: root.busy ? Theme.accent : Theme.softBorder
            border.width: 1

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: root.statusBanner
                        color: root.busy ? Theme.accent : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    PillButton {
                        visible: !root.busy
                        label: I18n.t("system.packagemanagertab.hide_log")
                        onClicked: root.showLog = false
                    }
                }

                Flickable {
                    id: logFlick
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: width
                    contentHeight: logEdit.implicitHeight

                    TextEdit {
                        id: logEdit
                        width: logFlick.width
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.Wrap
                        text: root.logText
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.pythonChecked && !root.pythonAvailable
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Theme.softBorder
        border.width: 1

        Text {
            anchors.centerIn: parent
            width: Math.min(parent.width - 40, 460)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: I18n.t("system.packagemanagertab.python_unavailable")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 13
        }
    }
}
