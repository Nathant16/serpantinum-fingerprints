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
        return !!(p && p.permissions && p.permissions.granted && p.permissions.granted.indexOf("exec") !== -1);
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
    readonly property string sensorStatusText: {
        if (!fingerprintTabRoot.canExec) return fingerprintTabRoot.tr("header.permission_required", "Permission required");
        if (installBusy) return fingerprintTabRoot.tr("install.installing_short", "Installing...");
        if (!probeDone) return fingerprintTabRoot.tr("header.checking_short", "Checking...");
        if (!fprintdInstalled) return fingerprintTabRoot.tr("header.not_installed", "fprintd not installed");
        if (hardwareAvailable) return fingerprintTabRoot.tr("guide.fingerprint.header.ready", "Sensor ready");
        if (sensorError !== "") return fingerprintTabRoot.tr("header.error", "Sensor error");
        return fingerprintTabRoot.tr("guide.fingerprint.header.not_found", "No sensor detected");
    }
    readonly property color sensorStatusColor: {
        if (!fingerprintTabRoot.canExec) return ThemeBackend.overlay1;
        if (installBusy) return ThemeBackend.yellow;
        if (!probeDone) return ThemeBackend.overlay1;
        if (!fprintdInstalled) return ThemeBackend.red;
        if (hardwareAvailable) return ThemeBackend.green;
        if (sensorError !== "") return ThemeBackend.red;
        return ThemeBackend.overlay1;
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

    // Animated reaction properties for the fingerprint icon in modal
    property real iconPulseScale: 1.0
    property real iconShakeX: 0.0
    property color iconCurrentColor: ThemeBackend.mauve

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
        if (fingerprintTabRoot.plugin && fingerprintTabRoot.plugin.shellSettings) {
            let current = Object.assign({}, fingerprintTabRoot.defaultLockscreenSettings, fingerprintTabRoot.readLockscreenSettings());
            current[key] = value;
            fingerprintTabRoot.plugin.shellSettings.set("lockscreen", current);
        }
        if (key === "fingerprintEnabled") fingerprintTabRoot.syncSettings();
    }

    function refreshHardware() {
        if (!fingerprintTabRoot.canExec || !fingerprintTabRoot.plugin || !fingerprintTabRoot.plugin.exec) {
            probeDone = true;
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
        probeDone = false;
        let started = fingerprintTabRoot.plugin.exec(["python3", fingerprintTabRoot.managerScript, "status"], function(code, out, err) {
            if (seq !== fingerprintTabRoot.probeSeq) return;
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
        enrollStatus = "ready";
        enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.place_finger", "Place your finger on the sensor");
        iconPulseScale = 1.0;
        iconShakeX = 0.0;
        iconCurrentColor = ThemeBackend.mauve;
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
                fingerprintTabRoot.deleteError = fingerprintTabRoot.tr("guide.fingerprint.enrolled.delete_failed", "Could not delete fingerprint: {error}").replace("{error}", message !== "" ? message : fallback);
            } else {
                fingerprintTabRoot.deleteError = "";
            }
            if (fingerprintTabRoot.hardwareAvailable) fingerprintTabRoot.refreshList();
        });
        if (!started) {
            fingerprintTabRoot.deleteBusy = false;
            fingerprintTabRoot.deleteError = fingerprintTabRoot.tr("guide.fingerprint.enrolled.delete_failed", "Could not delete fingerprint: {error}").replace("{error}", fingerprintTabRoot.tr("header.permission_required", "Permission required"));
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

    // Touch reaction animations
    SequentialAnimation {
        id: pulseAnim
        running: false
        NumberAnimation { target: fingerprintTabRoot; property: "iconPulseScale"; to: 1.32; duration: 140; easing.type: Easing.OutQuad }
        NumberAnimation { target: fingerprintTabRoot; property: "iconPulseScale"; to: 1.0; duration: 220; easing.type: Easing.OutBack }
    }

    SequentialAnimation {
        id: shakeAnim
        running: false
        NumberAnimation { target: fingerprintTabRoot; property: "iconShakeX"; to: -10; duration: 45 }
        NumberAnimation { target: fingerprintTabRoot; property: "iconShakeX"; to: 10; duration: 55 }
        NumberAnimation { target: fingerprintTabRoot; property: "iconShakeX"; to: -8; duration: 55 }
        NumberAnimation { target: fingerprintTabRoot; property: "iconShakeX"; to: 8; duration: 55 }
        NumberAnimation { target: fingerprintTabRoot; property: "iconShakeX"; to: 0; duration: 60 }
    }

    Timer {
        id: colorResetTimer
        interval: 650
        repeat: false
        onTriggered: {
            if (fingerprintTabRoot.enrollStatus !== "completed") {
                fingerprintTabRoot.iconCurrentColor = ThemeBackend.mauve;
            }
        }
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
                    if (msg.type === "started" || msg.type === "ready") {
                        fingerprintTabRoot.currentStage = 0;
                        fingerprintTabRoot.currentPercent = 0;
                        fingerprintTabRoot.enrollStatus = "ready";
                        fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.place_finger", "Place your finger on the sensor");
                        fingerprintTabRoot.iconCurrentColor = ThemeBackend.mauve;
                    } else if (msg.type === "progress") {
                        fingerprintTabRoot.currentStage = msg.stage || 0;
                        fingerprintTabRoot.currentPercent = msg.percent || 0;
                        fingerprintTabRoot.enrollStatus = msg.status || "stage_passed";
                        if (msg.status === "stage_passed") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.step_passed", "Lift finger and place it again");
                            fingerprintTabRoot.iconCurrentColor = ThemeBackend.green;
                            pulseAnim.restart();
                            colorResetTimer.restart();
                        } else if (msg.status === "retry_scan") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.retry", "Could not read. Try again");
                            fingerprintTabRoot.iconCurrentColor = ThemeBackend.peach;
                            shakeAnim.restart();
                            colorResetTimer.restart();
                        } else if (msg.status === "swipe_too_short") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.swipe_too_short", "Swipe too short. Try again slower");
                            fingerprintTabRoot.iconCurrentColor = ThemeBackend.peach;
                            shakeAnim.restart();
                            colorResetTimer.restart();
                        } else if (msg.status === "not_centered") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.not_centered", "Center your finger on the sensor");
                            fingerprintTabRoot.iconCurrentColor = ThemeBackend.peach;
                            shakeAnim.restart();
                            colorResetTimer.restart();
                        } else if (msg.status === "remove_retry") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.remove_retry", "Remove your finger and place it again");
                            fingerprintTabRoot.iconCurrentColor = ThemeBackend.peach;
                            shakeAnim.restart();
                            colorResetTimer.restart();
                        } else if (msg.message) {
                            fingerprintTabRoot.enrollMessage = msg.message;
                        }
                    } else if (msg.type === "completed") {
                        fingerprintTabRoot.currentStage = fingerprintTabRoot.enrollStages;
                        fingerprintTabRoot.currentPercent = 100;
                        fingerprintTabRoot.enrollStatus = "completed";
                        fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.success", "Fingerprint enrolled successfully!");
                        fingerprintTabRoot.iconCurrentColor = ThemeBackend.green;
                        pulseAnim.restart();
                        fingerprintTabRoot.refreshList();
                        autoCloseTimer.restart();
                    } else if (msg.type === "failed") {
                        fingerprintTabRoot.enrollStatus = "failed";
                        if (msg.status === "permission_denied") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.permission_denied", "Authentication was cancelled or permission was denied");
                        } else if (msg.status === "no_device") {
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.header.not_found_desc", "Biometric fingerprint reader was not found on this system");
                        } else {
                            fingerprintTabRoot.enrollMessage = msg.message || fingerprintTabRoot.tr("guide.fingerprint.enroll.failed", "Failed to enroll fingerprint");
                        }
                        fingerprintTabRoot.iconCurrentColor = ThemeBackend.red;
                        shakeAnim.restart();
                    } else if (msg.type === "finished") {
                        if (msg.success) {
                            fingerprintTabRoot.refreshList();
                        } else if (fingerprintTabRoot.enrollStatus !== "failed") {
                            fingerprintTabRoot.enrollStatus = "failed";
                            fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.failed", "Failed to enroll fingerprint");
                            fingerprintTabRoot.iconCurrentColor = ThemeBackend.red;
                            shakeAnim.restart();
                        }
                    }
                } catch(e) {}
            }
        }
        onExited: (exitCode) => {
            let wasEnrolling = fingerprintTabRoot.isEnrolling;
            fingerprintTabRoot.isEnrolling = false;
            if (wasEnrolling && fingerprintTabRoot.enrollStatus === "ready") {
                fingerprintTabRoot.enrollStatus = "failed";
                fingerprintTabRoot.enrollMessage = fingerprintTabRoot.tr("guide.fingerprint.enroll.failed", "Failed to enroll fingerprint");
                fingerprintTabRoot.iconCurrentColor = ThemeBackend.red;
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
    Timer {
        interval: 5000
        repeat: true
        running: fingerprintTabRoot.active && fingerprintTabRoot.canExec && fingerprintTabRoot.hardwareAvailable && !fingerprintTabRoot.isEnrolling
        onTriggered: {
            if (!fingerprintTabRoot.listBusy) fingerprintTabRoot.refreshList();
        }
    }

    onCanExecChanged: {
        if (!fingerprintTabRoot.canExec) {
            if (fingerprintTabRoot.isEnrolling || enrollProcess.running) fingerprintTabRoot.cancelEnrollment();
            fingerprintTabRoot.probeSeq = fingerprintTabRoot.probeSeq + 1;
            fingerprintTabRoot.listSeq = fingerprintTabRoot.listSeq + 1;
            fingerprintTabRoot.probeDone = true;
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

    Component {
        id: fingerCardDelegate
        SettingsRow {
            id: fingerCard
            required property var modelData
            required property int index

            Layout.fillWidth: true
            searchable: false

            title: fingerprintTabRoot.getFingerLabel(modelData)
            showIcon: false

            baseColor: ThemeBackend.glassActive
                ? Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity * 0.6)
                : Qt.alpha(ThemeBackend.surface0, 0.4)
            horizontalPadding: fingerprintTabRoot.s(12)
            verticalPadding: fingerprintTabRoot.s(10)
            spacing: fingerprintTabRoot.s(12)
            innerSpacing: 0
            bottomSpacing: 0

            DeleteButton {
                Layout.alignment: Qt.AlignVCenter
                size: fingerprintTabRoot.s(28)
                cornerRadius: fingerprintTabRoot.s(8)
                iconFontSize: fingerprintTabRoot.s(14)
                enabled: fingerprintTabRoot.canExec && !fingerprintTabRoot.deleteBusy
                onClicked: {
                    fingerprintTabRoot.deleteFinger(fingerCard.modelData);
                }
            }
        }
    }

    // 1. Sensor status
    SettingsBlob {
        SettingsRow {
            searchable: false
            icon: "󰈷"
            title: fingerprintTabRoot.tr("guide.fingerprint.header.title", "Fingerprints")
            description: fingerprintTabRoot.sensorDescription

            titleBadge: Component {
                Rectangle {
                    implicitWidth: sensorBadgeText.implicitWidth + fingerprintTabRoot.s(14)
                    implicitHeight: fingerprintTabRoot.s(18)
                    radius: fingerprintTabRoot.s(9)
                    color: Qt.alpha(fingerprintTabRoot.sensorStatusColor, 0.16)

                    Text {
                        id: sensorBadgeText
                        anchors.centerIn: parent
                        text: fingerprintTabRoot.sensorStatusText
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: fingerprintTabRoot.s(10)
                        font.weight: Font.Medium
                        color: fingerprintTabRoot.sensorStatusColor
                    }
                }
            }
        }
    }

    // 2. Install fprintd when it is missing
    SettingsBlob {
        visible: fingerprintTabRoot.probeDone && !fingerprintTabRoot.fprintdInstalled
        SettingsRow {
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
                textColor: ThemeBackend.crust
                enabled: fingerprintTabRoot.canExec && !fingerprintTabRoot.installBusy && fingerprintTabRoot.installSupported
                onClicked: fingerprintTabRoot.startInstall()
            }
        }
    }

    // 3. Master authentication toggle
    SettingsBlob {
        visible: fingerprintTabRoot.hardwareAvailable
        SettingsRow {
            searchable: false
            icon: "󰌾"
            title: fingerprintTabRoot.tr("guide.fingerprint.master.title", "Fingerprint authentication")
            description: fingerprintTabRoot.tr("guide.fingerprint.master.desc", "Allow unlocking the screen and authenticating with fingerprint")

            Toggle {
                id: fingerprintToggle
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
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

    // 3. Registered fingerprints
    CollapsibleSection {
        allowed: fingerprintTabRoot.hardwareAvailable
        open: fingerprintTabRoot.currentFingerprintEnabled
        row: objectsCard

        Rectangle {
            id: objectsCard
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            implicitHeight: objectsBoxCol.implicitHeight + fingerprintTabRoot.s(24)
            radius: ThemeBackend.borderRadius
            color: gf1.active
                ? "transparent"
                : (ThemeBackend.glassActive
                    ? Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity * 0.7)
                    : Qt.alpha(ThemeBackend.surface0, 0.4))
            clip: true

            GlassFill {
                id: gf1
                anchors.fill: parent
                radius: parent.radius
                tintColor: Qt.alpha(ThemeBackend.surface0, 0.4)
                tintAmount: 0.25
            }

            ColumnLayout {
                id: objectsBoxCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: fingerprintTabRoot.s(12)
                spacing: fingerprintTabRoot.s(10)

                // Section header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: fingerprintTabRoot.s(12)

                    IconButton {
                        enabled: false
                        size: fingerprintTabRoot.s(32)
                        Layout.preferredWidth: fingerprintTabRoot.s(32)
                        Layout.preferredHeight: fingerprintTabRoot.s(32)
                        Layout.alignment: Qt.AlignVCenter
                        cornerRadius: ThemeBackend.borderRadius
                        buttonIcon: "󰈷"
                        iconFontSize: fingerprintTabRoot.s(16)
                        accentColor: ThemeBackend.surface0
                        textColor: ThemeBackend.text
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        spacing: fingerprintTabRoot.s(2)

                        Text {
                            Layout.fillWidth: true
                            text: fingerprintTabRoot.tr("guide.fingerprint.objects_header.title", "Registered Fingerprints")
                            font.family: ThemeBackend.fontFamily
                            font.pixelSize: fingerprintTabRoot.s(14)
                            color: ThemeBackend.text
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: fingerprintTabRoot.tr("guide.fingerprint.objects_header.desc", "Manage enrolled fingerprints and add new fingers")
                            font.family: ThemeBackend.fontFamily
                            font.pixelSize: fingerprintTabRoot.s(11)
                            color: ThemeBackend.subtext0
                            elide: Text.ElideRight
                        }
                    }

                    IconButton {
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                        size: fingerprintTabRoot.s(32)
                        Layout.preferredWidth: fingerprintTabRoot.s(32)
                        Layout.preferredHeight: fingerprintTabRoot.s(32)
                        cornerRadius: fingerprintTabRoot.s(8)
                        buttonIcon: "󰐕"
                        iconFontSize: fingerprintTabRoot.s(14)
                        accentColor: ThemeBackend.surface0
                        textColor: isHoveredOrHighlighted ? ThemeBackend.text : ThemeBackend.overlay2
                        enabled: fingerprintTabRoot.canExec
                            && !fingerprintTabRoot.isEnrolling
                            && fingerprintTabRoot.hardwareAvailable
                            && fingerprintTabRoot.availableFingers.length > 0
                        onClicked: {
                            enrollPopup.openPopup();
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: fingerprintTabRoot.deleteError !== ""
                    text: fingerprintTabRoot.deleteError
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: fingerprintTabRoot.s(11)
                    color: ThemeBackend.red
                    wrapMode: Text.WordWrap
                }

                // List of enrolled fingerprints
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: fingerprintTabRoot.s(8)
                    visible: fingerprintTabRoot.enrolledFingers.length > 0

                    Repeater {
                        model: fingerprintTabRoot.enrolledFingers
                        delegate: fingerCardDelegate
                    }
                }

                // Empty state
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: fingerprintTabRoot.s(3)
                    visible: fingerprintTabRoot.enrolledFingers.length === 0

                    Text {
                        Layout.fillWidth: true
                        text: fingerprintTabRoot.tr("guide.fingerprint.enrolled.empty_title", "No fingerprints saved")
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: fingerprintTabRoot.s(13)
                        font.weight: Font.Medium
                        color: ThemeBackend.text
                    }

                    Text {
                        Layout.fillWidth: true
                        text: fingerprintTabRoot.tr("guide.fingerprint.enrolled.empty_desc", "Use the + button above to enroll a finger and unlock without typing your password")
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: fingerprintTabRoot.s(11)
                        color: ThemeBackend.subtext0
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }

    FingerprintEnrollPopup {
        id: enrollPopup
        tab: fingerprintTabRoot
        plugin: fingerprintTabRoot.plugin
    }
}
