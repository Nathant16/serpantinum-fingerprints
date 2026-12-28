import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs
import qs.reusables
import qs.sdk

// Fingerprints settings tab, adapted from Selion-dots' FingerprintTab.qml
// for the Serpantinum plugin settings-tab API (SettingsTab).
SettingsTab {
    id: fingerprintTabRoot

    spacing: Scaler.s(6)

    readonly property bool canExec: {
        let p = fingerprintTabRoot.plugin;
        if (!p || !p.permissions) return false;
        if (p.permissions.has) return p.permissions.has("exec");
        return !!(p.permissions.granted && p.permissions.granted.indexOf("exec") !== -1);
    }

    readonly property bool canShellSettings: {
        let p = fingerprintTabRoot.plugin;
        if (!p || !p.permissions || !p.shellSettings) return false;
        if (p.permissions.has) return p.permissions.has("shell-settings");
        return !!(p.permissions.granted && p.permissions.granted.indexOf("shell-settings") !== -1);
    }

    readonly property var defaultLockscreenSettings: ({
        "fingerprintEnabled": true,
        "attemptLimitEnabled": false,
        "passwordMaxAttempts": 5,
        "fingerprintMaxAttempts": 5,
        "backgroundMode": "follow",
        "customBackground": ""
    })

    function s(v) {
        return Scaler.s(v);
    }

    function tr(key, fallback) {
        return (fingerprintTabRoot.plugin && fingerprintTabRoot.plugin.t) ? fingerprintTabRoot.plugin.t(key, fallback) : fallback;
    }

    property bool currentFingerprintEnabled: true
    property bool probeDone: false
    property bool probeBusy: false
    property bool fprintdInstalled: true
    property string packageManager: ""
    property bool installSupported: false
    property string sensorError: ""
    property string deleteError: ""
    property bool deleteBusy: false
    property bool listBusy: false
    property int probeSeq: 0
    property int listSeq: 0

    readonly property var main: fingerprintTabRoot.plugin ? fingerprintTabRoot.plugin.main : null
    readonly property string installStage: fingerprintTabRoot.main ? fingerprintTabRoot.main.installStage : ""
    readonly property bool installBusy: installStage === "auth" || installStage === "installing"
    readonly property string installError: {
        let code = fingerprintTabRoot.main ? fingerprintTabRoot.main.installErrorCode : "";
        if (code === "") return "";
        if (code === "unsupported") return fingerprintTabRoot.tr("install.unsupported", "Install the fprintd package with your package manager to use the fingerprint reader.");
        if (code === "cancelled") return fingerprintTabRoot.tr("install.cancelled", "Installation was cancelled or authentication failed.");
        return fingerprintTabRoot.tr("install.failed", "Installation failed. See the terminal for details.");
    }
    readonly property string sensorDescription: {
        if (!fingerprintTabRoot.canExec) return fingerprintTabRoot.tr("header.permission_required_desc", "Allow the exec permission to check the fingerprint reader and manage fingerprints.");
        if (installStage === "auth") return fingerprintTabRoot.tr("install.auth", "Enter your password in the Serpantinum window. The terminal opens as soon as authentication succeeds.");
        if (installStage === "installing") return fingerprintTabRoot.tr("install.installing", "Installing fprintd in the terminal...");
        if (!probeDone) return fingerprintTabRoot.tr("guide.fingerprint.header.checking", "Checking fingerprint sensor...");
        if (!fprintdInstalled) return fingerprintTabRoot.tr("install.not_installed_desc", "fprintd is not installed. Install it to use the fingerprint reader.");
        if (!hardwareAvailable) {
            if (sensorError !== "") {
                return fingerprintTabRoot.tr("header.error_desc", "Could not read the fingerprint sensor: {error}").replace("{error}", sensorError);
            }
            return fingerprintTabRoot.tr("guide.fingerprint.header.not_found_desc", "Biometric fingerprint reader was not found on this system");
        }
        let desc = fingerprintTabRoot.tr("guide.fingerprint.header.desc", "Manage biometric authentication and fingerprint reader");
        return fingerprintTabRoot.deviceName !== "" ? (fingerprintTabRoot.deviceName + "  •  " + desc) : desc;
    }

    // Hardware and backend state
    property bool hardwareAvailable: false
    property string deviceName: ""
    property string scanType: "press"
    property int enrollStages: 10
    property var enrolledFingers: []

    readonly property var allFingers: [
        "right-index-finger",
        "right-thumb",
        "right-middle-finger",
        "right-ring-finger",
        "right-little-finger",
        "left-index-finger",
        "left-thumb",
        "left-middle-finger",
        "left-ring-finger",
        "left-little-finger"
    ]

    readonly property var availableFingers: {
        let list = [];
        for (let i = 0; i < allFingers.length; i++) {
            let f = allFingers[i];
            if (enrolledFingers.indexOf(f) === -1) {
                list.push(f);
            }
        }
        return list;
    }

    // Enrollment selection state
    property string selectedFingerName: availableFingers.length > 0 ? availableFingers[0] : "right-index-finger"

    // Active enrollment process state
    property bool isEnrolling: false
    property int currentStage: 0
    property int currentPercent: 0
    property string enrollStatus: "ready"
    property string enrollMessage: ""

    readonly property string managerScript: (fingerprintTabRoot.plugin && fingerprintTabRoot.plugin.path)
        ? (fingerprintTabRoot.plugin.path + "/fingerprint_manager.py")
        : "fingerprint_manager.py"

    function readLockscreenSettings() {
        if (!fingerprintTabRoot.plugin || !fingerprintTabRoot.plugin.shellSettings) return fingerprintTabRoot.defaultLockscreenSettings;
        let s = fingerprintTabRoot.plugin.shellSettings.get("lockscreen", fingerprintTabRoot.defaultLockscreenSettings);
        return (s && typeof s === "object") ? s : fingerprintTabRoot.defaultLockscreenSettings;
    }

    function syncSettings() {
        let s = fingerprintTabRoot.readLockscreenSettings();
        fingerprintTabRoot.currentFingerprintEnabled = s.fingerprintEnabled !== false;
    }

    function updateLockscreenSetting(key, value) {
        if (!fingerprintTabRoot.canShellSettings) return;
        let current = Object.assign({}, fingerprintTabRoot.defaultLockscreenSettings, fingerprintTabRoot.readLockscreenSettings());
        current[key] = value;
        fingerprintTabRoot.plugin.shellSettings.set("lockscreen", current);
        if (key === "fingerprintEnabled") fingerprintTabRoot.syncSettings();
    }

    function refreshHardware() {
        if (!fingerprintTabRoot.canExec || !fingerprintTabRoot.plugin || !fingerprintTabRoot.plugin.exec) {
            probeDone = true;
            probeBusy = false;
            hardwareAvailable = false;
            deviceName = "";
            enrolledFingers = [];
            sensorError = "";
            return;
        }
        listSeq = listSeq + 1;
        listBusy = false;
        probeSeq = probeSeq + 1;
        let seq = probeSeq;
        if (sensorError === "") probeDone = false;
        probeBusy = true;
        let started = fingerprintTabRoot.plugin.exec(["python3", fingerprintTabRoot.managerScript, "status"], function(code, out, err) {
            if (seq !== fingerprintTabRoot.probeSeq) return;
            fingerprintTabRoot.probeBusy = false;
            let parsed = false;
            try {
                let data = JSON.parse(String(out || "").trim());
                fingerprintTabRoot.fprintdInstalled = data.installed !== false;
                if (data.package_manager_label !== undefined) fingerprintTabRoot.packageManager = String(data.package_manager_label);
                else if (data.package_manager !== undefined) fingerprintTabRoot.packageManager = String(data.package_manager);
                if (data.install_supported !== undefined) fingerprintTabRoot.installSupported = Boolean(data.install_supported);
                fingerprintTabRoot.sensorError = data.error ? String(data.error) : "";
                fingerprintTabRoot.hardwareAvailable = Boolean(data.available);
                if (data.device) fingerprintTabRoot.deviceName = data.device;
                if (data.scan_type) fingerprintTabRoot.scanType = data.scan_type;
                if (data.stages) fingerprintTabRoot.enrollStages = Number(data.stages) || 10;
                if (!fingerprintTabRoot.hardwareAvailable) {
                    fingerprintTabRoot.deviceName = "";
                    fingerprintTabRoot.enrolledFingers = [];
                }
                parsed = true;
            } catch(e) {
                fingerprintTabRoot.sensorError = err ? String(err).trim() : "";
                fingerprintTabRoot.hardwareAvailable = false;
                fingerprintTabRoot.deviceName = "";
                fingerprintTabRoot.enrolledFingers = [];
            }
            fingerprintTabRoot.probeDone = true;
            if (parsed && fingerprintTabRoot.hardwareAvailable) {
                fingerprintTabRoot.refreshList();
            }
        });
        if (!started) {
            probeDone = true;
            probeBusy = false;
            hardwareAvailable = false;
        }
    }

    function startInstall() {
        if (!fingerprintTabRoot.canExec || fingerprintTabRoot.installBusy || !fingerprintTabRoot.installSupported) return;
        if (!fingerprintTabRoot.plugin || !fingerprintTabRoot.plugin.main) return;

        let termPrefix = "kitty -e";
        try {
            let launcher = fingerprintTabRoot.plugin && fingerprintTabRoot.plugin.shellSettings
                ? fingerprintTabRoot.plugin.shellSettings.get("launcher", null)
                : null;
            if (launcher && launcher.terminalCommand !== undefined && launcher.terminalCommand !== null && String(launcher.terminalCommand) !== "") {
                termPrefix = String(launcher.terminalCommand);
            }
        } catch(e) {}

        let openTerminalScript = (typeof Caching !== "undefined" && Caching.serpantinumDir)
            ? (Caching.serpantinumDir + "/scripts/update/open_terminal.sh")
            : "";
        let closePrompt = (typeof I18n !== "undefined") ? (I18n.t("updater.terminal.close_prompt", "Press Enter to close this window.") || "Press Enter to close this window.") : "Press Enter to close this window.";
        let runDir = (fingerprintTabRoot.plugin && fingerprintTabRoot.plugin.runDir) ? fingerprintTabRoot.plugin.runDir : "/tmp";

        fingerprintTabRoot.plugin.main.startInstall(fingerprintTabRoot.managerScript, runDir, openTerminalScript, termPrefix, closePrompt);
    }

    function refreshList() {
        if (!fingerprintTabRoot.canExec || !fingerprintTabRoot.hardwareAvailable) return;
        if (!fingerprintTabRoot.plugin || !fingerprintTabRoot.plugin.exec) return;
        listSeq = listSeq + 1;
        let seq = listSeq;
        listBusy = true;
        let started = fingerprintTabRoot.plugin.exec(["python3", fingerprintTabRoot.managerScript, "list"], function(code, out, err) {
            if (seq !== fingerprintTabRoot.listSeq) return;
            fingerprintTabRoot.listBusy = false;
            try {
                let data = JSON.parse(String(out || "").trim());
                if (data.installed !== undefined) fingerprintTabRoot.fprintdInstalled = data.installed !== false;
                if (data.available !== undefined) fingerprintTabRoot.hardwareAvailable = Boolean(data.available);
                if (data.error !== undefined) fingerprintTabRoot.sensorError = data.error ? String(data.error) : "";
                if (data.device !== undefined && data.device !== "") fingerprintTabRoot.deviceName = data.device;
                if (data.fingers && Array.isArray(data.fingers)) {
                    fingerprintTabRoot.enrolledFingers = data.fingers;
                }
                if (!fingerprintTabRoot.hardwareAvailable) {
                    fingerprintTabRoot.enrolledFingers = [];
                    if (fingerprintTabRoot.sensorError !== "") fingerprintTabRoot.deviceName = "";
                }
            } catch(e) {
                fingerprintTabRoot.sensorError = err ? String(err).trim() : "";
            }
        });
        if (!started) listBusy = false;
    }

    function getFingerLabel(fingerId) {
        return fingerprintTabRoot.tr("guide.fingerprint.fingers." + fingerId, fingerId);
    }

    function startEnrollment() {
        if (!fingerprintTabRoot.canExec) return;
        currentStage = 0;
        currentPercent = 0;
        enrollStatus = "starting";
        enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.starting", "Starting scanner...");
        isEnrolling = true;
        enrollProcess.command = ["python3", fingerprintTabRoot.managerScript, "enroll", selectedFingerName];
        enrollProcess.running = true;
    }

    function cancelEnrollment() {
        if (enrollProcess.running) {
            enrollProcess.running = false;
        }
        isEnrolling = false;
        enrollStatus = "ready";
        autoCloseTimer.stop();
        if (enrollPopup) enrollPopup.close();
    }

    function deleteFinger(finger) {
        if (!fingerprintTabRoot.canExec || fingerprintTabRoot.deleteBusy) return;
        if (!fingerprintTabRoot.plugin || !fingerprintTabRoot.plugin.exec) return;
        fingerprintTabRoot.deleteBusy = true;
        fingerprintTabRoot.deleteError = "";
        let started = fingerprintTabRoot.plugin.exec(["python3", fingerprintTabRoot.managerScript, "delete", finger], function(code, out, err) {
            fingerprintTabRoot.deleteBusy = false;
            let ok = false;
            let message = "";
            try {
                let data = JSON.parse(String(out || "").trim());
                ok = data.success === true;
                if (data.error) message = String(data.error);
            } catch(e) {
                if (err) message = String(err).trim();
            }
            if (!ok || code !== 0) {
                if (message === "" && err) message = String(err).trim();
                let fallback = fingerprintTabRoot.tr("guide.fingerprint.enrolled.delete_failed_unknown", "Unknown error");
                if (/PermissionDenied|Not Authorized/i.test(message)) {
                    fingerprintTabRoot.deleteError = fingerprintTabRoot.tr("guide.fingerprint.enroll.permission_denied", "Authentication was cancelled or permission was denied");
                } else {
                    fingerprintTabRoot.deleteError = message !== "" ? message : fallback;
                }
            } else {
                fingerprintTabRoot.deleteError = "";
            }
            if (fingerprintTabRoot.hardwareAvailable) fingerprintTabRoot.refreshList();
        });
        if (!started) {
            fingerprintTabRoot.deleteBusy = false;
            fingerprintTabRoot.deleteError = fingerprintTabRoot.tr("header.permission_required", "Permission required");
        }
    }

    // Let the shell close the enrollment modal first, not the whole settings window.
    function handleEscape() {
        if (enrollPopup && enrollPopup.opened) {
            if (enrollPopup.canClose) enrollPopup.close();
            return true;
        }
        return false;
    }

    Timer {
        id: autoCloseTimer
        interval: 1500
        repeat: false
        onTriggered: {
            enrollPopup.close();
        }
    }

    Process {
        id: enrollProcess
        running: false
        stdout: SplitParser {
            onRead: (raw) => {
                let line = String(raw || "").trim();
                if (!line) return;
                try {
                    let msg = JSON.parse(line);
                    if (msg.type === "started") {
                        fingerprintTabRoot.currentStage = 0;
                        fingerprintTabRoot.currentPercent = 0;
                        fingerprintTabRoot.enrollStatus = "starting";
                        fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.starting", "Starting scanner...");
                    } else if (msg.type === "ready") {
                        fingerprintTabRoot.currentStage = 0;
                        fingerprintTabRoot.currentPercent = 0;
                        fingerprintTabRoot.enrollStatus = "ready";
                        fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.place_finger", "Place your finger on the sensor");
                    } else if (msg.type === "progress") {
                        fingerprintTabRoot.currentStage = msg.stage || 0;
                        fingerprintTabRoot.currentPercent = msg.percent || 0;
                        fingerprintTabRoot.enrollStatus = msg.status || "stage_passed";
                        if (msg.status === "stage_passed") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.step_passed", "Lift finger and place it again");
                        } else if (msg.status === "retry_scan") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.retry", "Could not read. Try again");
                        } else if (msg.status === "swipe_too_short") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.swipe_too_short", "Swipe too short. Try again slower");
                        } else if (msg.status === "not_centered") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.not_centered", "Center your finger on the sensor");
                        } else if (msg.status === "remove_retry") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.remove_retry", "Remove your finger and place it again");
                        } else if (msg.status === "too_fast") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.too_fast", "Too fast. Try again slower");
                        } else if (msg.message) {
                            fingerprintTabRoot.enrollMessage = msg.message;
                        }
                    } else if (msg.type === "completed") {
                        fingerprintTabRoot.currentStage = fingerprintTabRoot.enrollStages;
                        fingerprintTabRoot.currentPercent = 100;
                        fingerprintTabRoot.enrollStatus = "completed";
                        fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.success", "Fingerprint enrolled successfully!");
                        fingerprintTabRoot.refreshList();
                        autoCloseTimer.restart();
                    } else if (msg.type === "failed") {
                        fingerprintTabRoot.enrollStatus = "failed";
                        let status = String(msg.status || "failed");
                        let fallback = fingerprintTabRoot.tr("guide.fingerprint.enroll.failed", "Failed to enroll fingerprint");
                        if (status === "permission_denied") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.permission_denied", "Authentication was cancelled or permission was denied");
                        } else if (status === "no_device") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.header.not_found_desc", "Biometric fingerprint reader was not found on this system");
                        } else if (status === "in_use") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.in_use", "Fingerprint reader is already in use by another program");
                        } else if (status === "duplicate") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.duplicate", "This fingerprint is already enrolled");
                        } else if (status === "data_full") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.data_full", "Fingerprint storage is full");
                        } else if (status === "disconnected") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.disconnected", "Fingerprint reader was disconnected");
                        } else if (status === "unknown_error") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.unknown_error", "Enrollment failed due to an unknown error");
                        } else if (status === "impossible" || status === "start_failed") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.start_failed", "Could not start enrollment: {error}").replace("{error}", msg.message || fallback);
                        } else if (status === "exception" || status === "unknown_result") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.failed_detail", "Could not enroll fingerprint: {error}").replace("{error}", msg.message || fallback);
                        } else {
                            fingerprintTabRoot.enrollMessage = fallback;
                        }
                        if (fingerprintTabRoot.plugin && fingerprintTabRoot.plugin.log) {
                            fingerprintTabRoot.plugin.log.warn("enroll failed [" + status + "]: " + String(msg.message || ""));
                        }
                    } else if (msg.type === "finished") {
                        if (msg.success) {
                            fingerprintTabRoot.refreshList();
                        } else if (fingerprintTabRoot.enrollStatus !== "failed") {
                            fingerprintTabRoot.enrollStatus = "failed";
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.failed", "Failed to enroll fingerprint");
                        }
                    }
                } catch(e) {}
            }
        }
        onExited: (exitCode) => {
            let wasEnrolling = fingerprintTabRoot.isEnrolling;
            fingerprintTabRoot.isEnrolling = false;
            if (wasEnrolling && (fingerprintTabRoot.enrollStatus === "ready" || fingerprintTabRoot.enrollStatus === "starting")) {
                fingerprintTabRoot.enrollStatus = "failed";
                fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.failed", "Failed to enroll fingerprint");
            }
        }
    }

    Timer {
        id: refreshAfterInstall
        interval: 350
        repeat: false
        onTriggered: fingerprintTabRoot.refreshHardware()
    }

    Connections {
        target: fingerprintTabRoot.main
        ignoreUnknownSignals: true
        function onInstallFinished(success) {
            if (success) {
                if (fingerprintTabRoot.active) refreshAfterInstall.restart();
            }
        }
        function onInstallStageChanged() {
            if (fingerprintTabRoot.main && fingerprintTabRoot.main.installStage === "installing") {
                if (fingerprintTabRoot.active && typeof ShellRouter !== "undefined") ShellRouter.close("guide");
            }
        }
    }

    // Auto-refresh timer so fingerprints update automatically while the tab is on screen.
    // Also retries the sensor probe when the last status/list call failed.
    Timer {
        interval: 5000
        repeat: true
        running: fingerprintTabRoot.active && fingerprintTabRoot.canExec && !fingerprintTabRoot.isEnrolling
            && (fingerprintTabRoot.hardwareAvailable || fingerprintTabRoot.sensorError !== "")
        onTriggered: {
            if (fingerprintTabRoot.sensorError !== "") {
                if (!fingerprintTabRoot.probeBusy) fingerprintTabRoot.refreshHardware();
            } else if (!fingerprintTabRoot.listBusy) {
                fingerprintTabRoot.refreshList();
            }
        }
    }

    onCanExecChanged: {
        if (!fingerprintTabRoot.canExec) {
            if (fingerprintTabRoot.isEnrolling || enrollProcess.running) fingerprintTabRoot.cancelEnrollment();
            fingerprintTabRoot.probeSeq = fingerprintTabRoot.probeSeq + 1;
            fingerprintTabRoot.listSeq = fingerprintTabRoot.listSeq + 1;
            fingerprintTabRoot.probeDone = true;
            fingerprintTabRoot.probeBusy = false;
            fingerprintTabRoot.hardwareAvailable = false;
            fingerprintTabRoot.deviceName = "";
            fingerprintTabRoot.enrolledFingers = [];
            fingerprintTabRoot.sensorError = "";
            fingerprintTabRoot.deleteError = "";
            fingerprintTabRoot.deleteBusy = false;
            fingerprintTabRoot.listBusy = false;
        } else if (fingerprintTabRoot.active) {
            fingerprintTabRoot.refreshHardware();
        }
    }

    onActiveChanged: {
        if (active) {
            syncSettings();
            refreshHardware();
        } else {
            if (enrollPopup) enrollPopup.close();
            if (fingerprintTabRoot.isEnrolling || enrollProcess.running) {
                cancelEnrollment();
            }
        }
    }

    Component.onCompleted: {
        syncSettings();
        if (fingerprintTabRoot.active) refreshHardware();
    }

    // 1. Sensor status (hidden while the fprintd install card already explains the state)
    SettingsBlob {
        visible: !(fingerprintTabRoot.probeDone && !fingerprintTabRoot.fprintdInstalled)
        SettingsRow {
            rootObj: fingerprintTabRoot.effectiveRootObj
            searchable: false
            icon: "󰈷"
            title: fingerprintTabRoot.tr("guide.fingerprint.header.title", "Fingerprints")
            description: fingerprintTabRoot.sensorDescription
            wrapText: true

        }
    }

    // 2. Install fprintd when it is missing
    SettingsBlob {
        visible: fingerprintTabRoot.probeDone && !fingerprintTabRoot.fprintdInstalled
        SettingsRow {
            rootObj: fingerprintTabRoot.effectiveRootObj
            searchable: false
            icon: "󰏗"
            title: fingerprintTabRoot.installBusy
                ? fingerprintTabRoot.tr("install.installing_short", "Installing...")
                : fingerprintTabRoot.tr("install.title", "fprintd is not installed")
            description: {
                if (fingerprintTabRoot.installStage === "auth") return fingerprintTabRoot.tr("install.auth", "Enter your password in the Serpantinum window. The terminal opens as soon as authentication succeeds.");
                if (fingerprintTabRoot.installStage === "installing") return fingerprintTabRoot.tr("install.installing", "Installing fprintd in the terminal...");
                if (fingerprintTabRoot.installError !== "") return fingerprintTabRoot.installError;
                if (!fingerprintTabRoot.installSupported) return fingerprintTabRoot.tr("install.unsupported", "Install the fprintd package with your package manager to use the fingerprint reader.");
                let desc = fingerprintTabRoot.tr("install.desc", "Install fprintd with {manager} to use the fingerprint reader. You will confirm with your password in the system window, then a terminal opens to run the installation.");
                let mgr = fingerprintTabRoot.packageManager !== "" ? fingerprintTabRoot.packageManager : "your package manager";
                return desc.replace("{manager}", mgr);
            }
            wrapText: true

            ClickButton {
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                implicitHeight: fingerprintTabRoot.s(32)
                horizontalPadding: fingerprintTabRoot.s(12)
                cornerRadius: ThemeBackend.borderRadius
                buttonText: fingerprintTabRoot.installBusy
                    ? fingerprintTabRoot.tr("install.installing_short", "Installing...")
                    : fingerprintTabRoot.tr("install.button", "Install fprintd")
                buttonIcon: fingerprintTabRoot.installBusy ? "󰔟" : "󰇚"
                iconFontSize: fingerprintTabRoot.s(14)
                textFontSize: fingerprintTabRoot.s(12)
                accentColor: ThemeBackend.mauve
                textColor: ThemeBackend.liquidGlass ? ThemeBackend.text : ThemeBackend.crust
                enabled: fingerprintTabRoot.canExec && !fingerprintTabRoot.installBusy && fingerprintTabRoot.installSupported
                opacity: enabled ? 1.0 : 0.5
                onClicked: fingerprintTabRoot.startInstall()
            }
        }
    }

    // 3. Master authentication toggle
    SettingsBlob {
        visible: fingerprintTabRoot.hardwareAvailable
        SettingsRow {
            rootObj: fingerprintTabRoot.effectiveRootObj
            searchable: false
            icon: "󰌾"
            title: fingerprintTabRoot.tr("guide.fingerprint.master.title", "Fingerprint authentication")
            description: fingerprintTabRoot.canShellSettings
                ? fingerprintTabRoot.tr("guide.fingerprint.master.desc", "Allow unlocking the screen and authenticating with fingerprint")
                : fingerprintTabRoot.tr("guide.fingerprint.master.permission_required_desc", "Allow the shell-settings permission to change fingerprint login.")

            Toggle {
                id: fingerprintToggle
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                enabled: fingerprintTabRoot.canShellSettings
                opacity: enabled ? 1.0 : 0.5
                checked: fingerprintTabRoot.currentFingerprintEnabled
                accentColor: ThemeBackend.mauve
                baseColor: ThemeBackend.surface1
                handleColor: ThemeBackend.crust
                handleOffColor: ThemeBackend.text
                onToggled: function(val) {
                    fingerprintTabRoot.updateLockscreenSetting("fingerprintEnabled", val);
                    fingerprintToggle.checked = Qt.binding(function() {
                        return fingerprintTabRoot.currentFingerprintEnabled;
                    });
                }
            }
        }
    }

    // 4. Registered fingerprints
    SettingsGroup {
        id: registeredGroup
        visible: fingerprintTabRoot.hardwareAvailable
        rootObj: fingerprintTabRoot.effectiveRootObj
        settingId: "fingerprint_registered"
        searchKeywords: "fingerprint registered saved enrolled delete add scan biometric"
        icon: "󰈷"
        title: fingerprintTabRoot.tr("guide.fingerprint.objects_header.title", "Registered fingerprints")
        description: fingerprintTabRoot.tr("guide.fingerprint.objects_header.desc", "Manage enrolled fingerprints and add new fingers")
        expanded: true

        ClickButton {
            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
            implicitHeight: fingerprintTabRoot.s(32)
            horizontalPadding: fingerprintTabRoot.s(12)
            buttonText: fingerprintTabRoot.tr("guide.fingerprint.enrolled.add_button", "Add")
            buttonIcon: "󰐕"
            iconFontSize: fingerprintTabRoot.s(14)
            textFontSize: fingerprintTabRoot.s(12)
            accentColor: ThemeBackend.mauve
            textColor: ThemeBackend.liquidGlass ? ThemeBackend.text : ThemeBackend.crust
            cornerRadius: ThemeBackend.borderRadius
            enabled: fingerprintTabRoot.canExec
                && !fingerprintTabRoot.isEnrolling
                && fingerprintTabRoot.availableFingers.length > 0
            opacity: enabled ? 1.0 : 0.5
            onClicked: {
                enrollPopup.openPopup();
            }
        }

        subSettings: [
            Repeater {
                model: fingerprintTabRoot.enrolledFingers

                delegate: SettingsRow {
                    required property var modelData
                    rootObj: fingerprintTabRoot.effectiveRootObj
                    searchable: false
                    baseColor: Qt.alpha(ThemeBackend.surface1, 0.35)
                    icon: "󰈷"
                    title: fingerprintTabRoot.getFingerLabel(modelData)
                    description: fingerprintTabRoot.tr("guide.fingerprint.enrolled.item_desc", "Biometric unlock active")

                    DeleteButton {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        size: fingerprintTabRoot.s(28)
                        cornerRadius: fingerprintTabRoot.s(8)
                        iconFontSize: fingerprintTabRoot.s(14)
                        enabled: fingerprintTabRoot.canExec && !fingerprintTabRoot.deleteBusy
                        opacity: enabled ? 1.0 : 0.5
                        onClicked: fingerprintTabRoot.deleteFinger(modelData)
                    }
                }
            },

            SettingsRow {
                visible: fingerprintTabRoot.enrolledFingers.length === 0
                rootObj: fingerprintTabRoot.effectiveRootObj
                searchable: false
                baseColor: Qt.alpha(ThemeBackend.surface1, 0.35)
                showIcon: false
                title: fingerprintTabRoot.tr("guide.fingerprint.enrolled.empty_title", "No fingerprints saved")
                description: fingerprintTabRoot.tr("guide.fingerprint.enrolled.empty_desc", "Use the Add button above to enroll a finger and unlock without typing your password")
                wrapText: true
            },

            SettingsRow {
                visible: fingerprintTabRoot.deleteError !== ""
                rootObj: fingerprintTabRoot.effectiveRootObj
                searchable: false
                baseColor: Qt.alpha(ThemeBackend.red, 0.10)
                icon: "󰅙"
                iconTextColor: ThemeBackend.red
                title: fingerprintTabRoot.tr("guide.fingerprint.enrolled.delete_failed_title", "Could not delete fingerprint")
                description: fingerprintTabRoot.deleteError
                wrapText: true
            }
        ]
    }

    FingerprintEnrollPopup {
        id: enrollPopup
        tab: fingerprintTabRoot
        plugin: fingerprintTabRoot.plugin
    }
}
