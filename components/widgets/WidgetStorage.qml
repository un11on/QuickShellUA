pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

QtObject {
    id: root

    readonly property int currentSchemaVersion: 1
    readonly property string storagePath: Quickshell.shellDir + "/widgets.json"
    readonly property int maxSaveRetries: 5

    property bool loaded: false
    property bool writable: true
    property bool saving: false
    property string errorMessageKey: ""
    property var errorMessageParams: ({})
    readonly property string errorMessage: root.errorMessageKey !== ""
        ? I18n.t(root.errorMessageKey, root.errorMessageParams)
        : ""
    property var storedInstances: []
    property var pendingInstances: null
    property bool _backupTried: false
    property bool _lastGoodTried: false
    // True once the main file has been successfully loaded or written.
    // Prevents clobbering an existing widgets.json.bak on a first-run
    // (missing main file) with a brand-new empty document.
    property bool _hasConfirmedMain: false

    // Exact content currently confirmed on disk (successful load or save).
    // Used to refresh widgets.json.bak before a new main write.
    property string _confirmedText: ""
    // Monotonic change counter. Every requestSave() starts a new revision.
    property int _revision: 0
    // Revision/text of the write that is currently in flight (-1 when idle).
    property int _inflightRevision: -1
    property string _inflightText: ""
    property int _retryCount: 0

    property FileView backupFile: FileView {
        path: root.storagePath + ".bak"
        blockLoading: true
        atomicWrites: true
        printErrors: false

        onLoaded: {
            if (root._backupTried)
                root.acceptText(text(), true)
        }

        onLoadFailed: function(error) {
            if (root._backupTried) {
                root._backupTried = false
                root._lastGoodTried = true
                lastGoodBackupFile.reload()
            }
        }

        onSaveFailed: function(error) {
            // The main file is authoritative. A failed .bak write must not
            // discard pending changes nor report the main save as failed.
            console.warn("WidgetStorage: unable to write widgets.json.bak: " + FileViewError.toString(error))
        }
    }

    // Secondary immutable-until-valid-read safety snapshot (widgets.json.last-good.bak)
    property FileView lastGoodBackupFile: FileView {
        path: root.storagePath + ".last-good.bak"
        blockLoading: true
        atomicWrites: true
        printErrors: false

        onLoaded: {
            if (root._lastGoodTried)
                root.acceptText(text(), true)
        }

        onLoadFailed: function(error) {
            if (root._lastGoodTried)
                root.failLoad("widgets.widgetstorage.unable_to_load_backup", {
                    error: FileViewError.toString(error)
                })
        }

        onSaveFailed: function(error) {
            console.warn("WidgetStorage: unable to write widgets.json.last-good.bak: " + FileViewError.toString(error))
        }
    }

    function validArray(value) {
        return Array.isArray(value) ? value : []
    }

    function migrate(document) {
        var data = document && typeof document === "object" ? document : ({})
        var version = Number(data.schemaVersion || 0)

        if (version === 0 && Array.isArray(data.instances)) {
            data.schemaVersion = 1
            version = 1
        }

        if (version !== root.currentSchemaVersion)
            throw new Error("Unsupported widget schema version: " + version)

        return {
            schemaVersion: root.currentSchemaVersion,
            instances: root.validArray(data.instances)
        }
    }

    function clearErrorMessage() {
        root.errorMessageKey = ""
        root.errorMessageParams = ({})
    }

    function setErrorMessage(key, params) {
        root.errorMessageKey = String(key || "")
        root.errorMessageParams = params && typeof params === "object" ? params : ({})
    }

    function failLoad(key, params) {
        root.setErrorMessage(key, params)
        root.writable = false
        root._backupTried = false
        root._lastGoodTried = false
        root._hasConfirmedMain = false
        root.loaded = true
    }

    function acceptText(text, fromBackup) {
        var migrated
        try {
            var parsed = JSON.parse(text)
            migrated = root.migrate(parsed)
        } catch (e) {
            var message = String(e)
            // A newer schema is valid data we must not overwrite with an older
            // backup. Refuse to save instead of "repairing" it.
            if (!fromBackup && message.indexOf("Unsupported widget schema version") >= 0) {
                root.failLoad("widgets.widgetstorage.invalid_data", { message: message })
                return
            }
            if (fromBackup && root._backupTried && !root._lastGoodTried) {
                root._backupTried = false
                root._lastGoodTried = true
                lastGoodBackupFile.reload()
                return
            }
            if (fromBackup) {
                root.failLoad("widgets.widgetstorage.invalid_backup_also_unusable", {
                    message: message
                })
            } else {
                // Main JSON is corrupt/unreadable: keep loaded=false and try .bak.
                root._backupTried = true
                root.setErrorMessage("widgets.widgetstorage.invalid_data", {
                    message: message
                })
                backupFile.reload()
            }
            return
        }

        root.storedInstances = JSON.parse(JSON.stringify(migrated.instances))
        root.writable = true
        root._backupTried = false
        root._lastGoodTried = false
        root.loaded = true

        if (fromBackup) {
            // Recovered from .bak / .last-good.bak: repair main file through normal path.
            root.setErrorMessage("widgets.widgetstorage.corrupt_recovered")
            root._confirmedText = ""
            root.pendingInstances = JSON.parse(JSON.stringify(migrated.instances))
            root._revision++
            root._retryCount = 0
            saveTimer.restart()
        } else {
            root.clearErrorMessage()
            root._confirmedText = text
            root._hasConfirmedMain = true
            if (text && text.trim() !== "")
                lastGoodBackupFile.setText(text)
        }
    }

    function requestSave(instances) {
        if (!root.loaded || !root.writable)
            return false
        root.pendingInstances = JSON.parse(JSON.stringify(instances || []))
        root._revision++
        root._retryCount = 0
        retryTimer.stop()
        saveTimer.restart()
        return true
    }

    function reload() {
        root.loaded = false
        root.clearErrorMessage()
        root._backupTried = false
        // Do not touch pendingInstances or storedInstances here;
        // they are only updated after a successful acceptText().
        storageFile.reload()
    }

    function documentText() {
        return JSON.stringify({
            schemaVersion: root.currentSchemaVersion,
            instances: root.pendingInstances
        }, null, 4)
    }

    function writeBackup(text) {
        if (text.length === 0)
            return
        // FileView adopts the payload of a failed write as its cached state.
        // If the cache already equals this payload, vary trailing whitespace
        // so the write is a real attempt instead of a silent no-op.
        var payload = text
        if (backupFile.text() === payload)
            payload = payload + "\n"
        backupFile.setText(payload)
    }

    function saveNow() {
        if (!root.loaded || !root.writable)
            return
        if (root.saving)
            return
        if (root.pendingInstances === null)
            return

        var text = root.documentText()
        root.clearErrorMessage()

        // The file already holds exactly the last confirmed content, so there
        // is nothing to write and FileView would not emit saved().
        if (text === root._confirmedText) {
            root.confirmSave(text, root._revision)
            return
        }

        // FileView keeps the payload of a failed write in state.data. That
        // payload was never confirmed on disk, so force a distinct write.
        if (storageFile.text() === text)
            text = text + "\n"

        root.saving = true
        root._inflightRevision = root._revision
        root._inflightText = text

        // Keep the last confirmed state in .bak before touching the main file.
        // The backup is never removed; it is replaced only by a newer state
        // after that state has been confirmed on disk.
        root.writeBackup(root._confirmedText)

        storageFile.setText(text)
    }

    function confirmSave(text, revision) {
        var hadConfirmedMain = root._hasConfirmedMain
        root.saving = false
        root._inflightRevision = -1
        root._inflightText = ""
        root._confirmedText = text
        root._retryCount = 0
        root.clearErrorMessage()
        root._hasConfirmedMain = true

        // Mirror the confirmed state into .bak only after the main write
        // succeeded, so recovery never points at unconfirmed data. On a
        // first-run (no previously confirmed main) the pre-existing .bak
        // is left untouched.
        if (hadConfirmedMain)
            root.writeBackup(text)

        if (root._revision === revision) {
            root.pendingInstances = null
        } else {
            // Newer changes arrived while the previous write was in flight.
            saveTimer.restart()
        }
    }

    function handleSaveFailed(error) {
        root.saving = false
        root._inflightRevision = -1
        root._inflightText = ""
        root.setErrorMessage("widgets.widgetstorage.unable_to_save", {
            error: FileViewError.toString(error)
        })

        // pendingInstances is intentionally kept: the change set stays in
        // memory and is retried with bounded backoff.
        if (root._retryCount >= root.maxSaveRetries)
            return
        var delay = Math.min(15000, 1000 * Math.pow(2, root._retryCount))
        root._retryCount++
        retryTimer.interval = delay
        retryTimer.restart()
    }

    property FileView storageFile: FileView {
        id: storageFile
        path: root.storagePath
        blockLoading: true
        atomicWrites: true
        printErrors: false

        onLoaded: root.acceptText(text(), false)

        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound) {
                // First run: an empty document is valid. Create it.
                root.storedInstances = []
                root.clearErrorMessage()
                root.writable = true
                root.loaded = true
                root._confirmedText = ""
                root._hasConfirmedMain = false
                root._backupTried = false
                root.pendingInstances = []
                root._revision++
                root._retryCount = 0
                saveTimer.restart()
            } else if (!root._backupTried) {
                root._backupTried = true
                backupFile.reload()
            } else {
                root.failLoad("widgets.widgetstorage.unable_to_load", {
                    error: FileViewError.toString(error)
                })
            }
        }

        onSaved: root.confirmSave(root._inflightText, root._inflightRevision)

        onSaveFailed: function(error) {
            root.handleSaveFailed(error)
        }
    }

    property Timer saveTimer: Timer {
        id: saveTimer
        interval: 650
        repeat: false
        onTriggered: root.saveNow()
    }

    property Timer retryTimer: Timer {
        id: retryTimer
        repeat: false
        onTriggered: root.saveNow()
    }
}
