import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import qs
import qs.reusables

GuideModal {
    id: enrollPopup

    rootObj: tab ? tab.effectiveRootObj : null
    title: t("guide.fingerprint.modal.title", "Add fingerprint")
    preferredWidth: s(420)
    padding: s(20)
    cornerRadius: ThemeBackend.clampedBorderRadius
    contentSpacing: s(16)
    showCloseButton: canClose
    closePolicy: canClose ? (Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent) : Popup.NoAutoClose

    property var tab: null
    property var plugin: null
    property real iconScale: 1.0

    function s(v) {
        return Scaler.s(v);
    }

    function t(key, fallback) {
        return (enrollPopup.plugin && enrollPopup.plugin.t) ? enrollPopup.plugin.t(key, fallback) : fallback;
    }

    readonly property bool isEnrolling: tab ? tab.isEnrolling : false
    readonly property bool isCompleted: tab ? (tab.enrollStatus === "completed") : false
    readonly property bool canClose: !isEnrolling && !isCompleted
    readonly property color stateColor: {
        if (!tab) return ThemeBackend.mauve;
        let st = tab.enrollStatus;
        if (st === "completed" || st === "stage_passed") return ThemeBackend.green;
        if (st === "failed") return ThemeBackend.red;
        if (st === "retry_scan" || st === "swipe_too_short" || st === "not_centered" || st === "remove_retry") return ThemeBackend.peach;
        return ThemeBackend.mauve;
    }
    readonly property color messageColor: {
        if (!tab) return ThemeBackend.text;
        let st = tab.enrollStatus;
        if (st === "failed") return ThemeBackend.red;
        if (st === "retry_scan" || st === "swipe_too_short" || st === "not_centered" || st === "remove_retry") return ThemeBackend.peach;
        return ThemeBackend.text;
    }

    enter: Transition {
        ParallelAnimation {
            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 180; easing.type: Easing.OutCubic }
            NumberAnimation { property: "scale"; from: 0.94; to: 1.0; duration: 240; easing.type: Easing.OutCubic }
        }
    }

    exit: Transition {
        ParallelAnimation {
            NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 140; easing.type: Easing.InCubic }
            NumberAnimation { property: "scale"; from: 1.0; to: 0.97; duration: 140; easing.type: Easing.InCubic }
        }
    }

    Connections {
        target: enrollPopup.tab
        ignoreUnknownSignals: true
        function onEnrollStatusChanged() {
            if (!enrollPopup.tab) return;
            let st = enrollPopup.tab.enrollStatus;
            if (st === "stage_passed" || st === "completed") iconPop.restart();
        }
    }

    SequentialAnimation {
        id: iconPop
        NumberAnimation { target: enrollPopup; property: "iconScale"; to: 1.06; duration: 100; easing.type: Easing.OutQuad }
        NumberAnimation { target: enrollPopup; property: "iconScale"; to: 1.0; duration: 360; easing.type: Easing.OutQuint }
    }

    function openPopup() {
        if (!tab || tab.availableFingers.length === 0) return;
        tab.selectedFingerName = tab.availableFingers[0];
        tab.currentStage = 0;
        tab.currentPercent = 0;
        tab.enrollStatus = "ready";
        tab.enrollMessage = t("guide.fingerprint.enroll.place_finger", "Place your finger on the sensor");
        iconScale = 1.0;
        open();
    }

    onOpened: {
        if (modalFingerDropdown && tab) {
            let idx = tab.availableFingers.indexOf(tab.selectedFingerName);
            modalFingerDropdown.currentIndex = idx >= 0 ? idx : 0;
        }
        // Keep keyboard focus inside the modal so Escape closes it first.
        if (contentItem) contentItem.forceActiveFocus();
    }

    onClosed: {
        if (modalFingerDropdown && modalFingerDropdown.isOpen) {
            modalFingerDropdown.closePopup();
        }
        if (tab && tab.isEnrolling) {
            tab.cancelEnrollment();
        }
    }

    // Selected finger while scanning.
    Text {
        Layout.fillWidth: true
        visible: tab && tab.isEnrolling
        horizontalAlignment: Text.AlignHCenter
        text: (tab && tab.isEnrolling) ? tab.getFingerLabel(tab.selectedFingerName) : ""
        font.family: ThemeBackend.fontFamily
        font.pixelSize: s(11)
        color: ThemeBackend.subtext0
        elide: Text.ElideRight
    }

    // Native settings-style icon tile.
    Rectangle {
        Layout.alignment: Qt.AlignHCenter
        implicitWidth: s(64)
        implicitHeight: s(64)
        radius: ThemeBackend.borderRadius
        color: Qt.alpha(enrollPopup.stateColor, 0.16)
        scale: enrollPopup.iconScale
        Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }

        Text {
            anchors.centerIn: parent
            text: tab && tab.enrollStatus === "completed" ? "󰄬" : "󰈷"
            font.family: ThemeBackend.iconFont
            font.pixelSize: s(30)
            color: enrollPopup.stateColor
            Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
        }
    }

    // Instruction / status message
    Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: tab ? tab.enrollMessage : ""
        font.family: ThemeBackend.fontFamily
        font.pixelSize: s(13)
        font.weight: Font.Medium
        color: enrollPopup.messageColor
        Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
    }

    // Stage progress
    ColumnLayout {
        Layout.fillWidth: true
        visible: tab && (tab.isEnrolling || tab.enrollStatus === "completed")
        spacing: s(8)

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: t("guide.fingerprint.modal.stage_info", "Stage %1 of %2 (%3%)")
                .arg(tab ? tab.currentStage : 0)
                .arg(tab ? tab.enrollStages : 10)
                .arg(tab ? tab.currentPercent : 0)
            font.family: ThemeBackend.fontFamily
            font.pixelSize: s(11)
            color: ThemeBackend.subtext0
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: s(4)
            radius: s(2)
            color: ThemeBackend.surface0
            clip: true

            Rectangle {
                height: parent.height
                width: parent.width * Math.max(0, Math.min(1, (tab ? tab.currentPercent : 0) / 100.0))
                radius: s(2)
                color: enrollPopup.stateColor
                Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
            }
        }
    }

    // Finger picker
    Dropdown {
        id: modalFingerDropdown
        Layout.fillWidth: true
        visible: tab && !tab.isEnrolling && tab.enrollStatus !== "completed"
        implicitHeight: s(34)
        options: {
            if (!tab) return [];
            let opts = [];
            for (let i = 0; i < tab.availableFingers.length; i++) {
                opts.push(tab.getFingerLabel(tab.availableFingers[i]));
            }
            return opts;
        }
        currentIndex: 0
        accentColor: ThemeBackend.mauve
        baseColor: ThemeBackend.surface0
        hoverColor: ThemeBackend.surface1
        dropdownColor: ThemeBackend.surface0
        borderColor: Qt.alpha(ThemeBackend.surface2, 0.6)
        textColor: ThemeBackend.text
        activeTextColor: ThemeBackend.crust
        fontPixelSize: s(12)
        onValueChanged: function(index, value) {
            if (tab && index >= 0 && index < tab.availableFingers.length) {
                tab.selectedFingerName = tab.availableFingers[index];
            }
        }
    }

    // Actions
    RowLayout {
        Layout.fillWidth: true
        spacing: s(8)

        Item { Layout.fillWidth: true }

        ClickButton {
            visible: tab && !tab.isEnrolling && tab.enrollStatus !== "completed"
            implicitHeight: s(34)
            horizontalPadding: s(16)
            cornerRadius: ThemeBackend.borderRadius
            buttonText: t("guide.fingerprint.modal.cancel", "Cancel")
            accentColor: ThemeBackend.surface0
            textColor: ThemeBackend.text
            iconFontSize: s(15)
            textFontSize: s(12)
            onClicked: enrollPopup.close()
        }

        ClickButton {
            visible: tab && !tab.isEnrolling && tab.enrollStatus !== "completed"
            implicitHeight: s(34)
            horizontalPadding: s(16)
            cornerRadius: ThemeBackend.borderRadius
            buttonText: t("guide.fingerprint.modal.start", "Start scan")
            buttonIcon: "󰐕"
            accentColor: ThemeBackend.mauve
            textColor: ThemeBackend.liquidGlass ? ThemeBackend.text : ThemeBackend.crust
            iconFontSize: s(15)
            textFontSize: s(12)
            enabled: tab && tab.availableFingers.length > 0
            opacity: enabled ? 1.0 : 0.5
            onClicked: {
                if (tab) tab.startEnrollment();
            }
        }

        ClickButton {
            visible: tab && (tab.isEnrolling || tab.enrollStatus === "completed")
            implicitHeight: s(34)
            horizontalPadding: s(16)
            cornerRadius: ThemeBackend.borderRadius
            buttonText: (tab && tab.enrollStatus === "completed")
                ? t("guide.fingerprint.modal.done", "Done")
                : t("guide.fingerprint.modal.cancel", "Cancel")
            buttonIcon: (tab && tab.enrollStatus === "completed") ? "󰄬" : "󰅖"
            accentColor: (tab && tab.enrollStatus === "completed") ? ThemeBackend.mauve : ThemeBackend.surface0
            textColor: (tab && tab.enrollStatus === "completed")
                ? (ThemeBackend.liquidGlass ? ThemeBackend.text : ThemeBackend.crust)
                : ThemeBackend.text
            iconFontSize: s(15)
            textFontSize: s(12)
            onClicked: {
                if (tab) {
                    if (tab.enrollStatus === "completed") {
                        enrollPopup.close();
                    } else {
                        tab.cancelEnrollment();
                    }
                }
            }
        }
    }
}
