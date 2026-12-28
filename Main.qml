import QtQuick
import Quickshell.Io
import qs.sdk

PluginMain {
    id: root

    readonly property bool canExec: {
        let p = root.plugin;
        return !!(p && p.permissions && p.permissions.granted && p.permissions.granted.indexOf("exec") !== -1);
    }

    property bool installRunning: false
    property string installStage: ""
    property string installErrorCode: ""

    signal installFinished(bool success)

    function startInstall(managerScript, runDir, openTerminalScript, termPrefix, closePrompt) {
        if (!root.canExec || root.installRunning) return;
        root.installErrorCode = "";
        root.installStage = "auth";
        root.installRunning = true;
        installProcess.command = ["python3", managerScript, "install", runDir, openTerminalScript, termPrefix, closePrompt];
        installProcess.running = true;
    }

    Process {
        id: installProcess
        running: false
        stdout: SplitParser {
            onRead: (raw) => {
                let line = String(raw || "").trim();
                if (!line) return;
                try {
                    let msg = JSON.parse(line);
                    if (msg.type === "auth") {
                        root.installStage = "auth";
                    } else if (msg.type === "installing") {
                        root.installStage = "installing";
                    } else if (msg.type === "finished") {
                        root.installRunning = false;
                        if (msg.success) {
                            root.installStage = "";
                            root.installErrorCode = "";
                            root.installFinished(true);
                        } else {
                            root.installStage = "failed";
                            root.installErrorCode = String(msg.error || "failed");
                            root.installFinished(false);
                        }
                    }
                } catch(e) {}
            }
        }
        onExited: (exitCode) => {
            root.installRunning = false;
            if (root.installStage === "auth" || root.installStage === "installing") {
                root.installStage = "failed";
                root.installErrorCode = "cancelled";
                root.installFinished(false);
            }
        }
    }
}
