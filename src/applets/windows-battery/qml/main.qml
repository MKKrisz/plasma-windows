/*
    SPDX-FileCopyrightText: 2011 Sebastian Kügler <sebas@kde.org>
    SPDX-FileCopyrightText: 2011 Viranch Mehta <viranch.mehta@gmail.com>
    SPDX-FileCopyrightText: 2013-2015 Kai Uwe Broulik <kde@privat.broulik.de>
    SPDX-FileCopyrightText: 2021-2022 ivan tkachenko <me@ratijas.tk>
    SPDX-FileCopyrightText: 2023 Natalie Clarius <natalie.clarius@kde.org>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.0-or-later
*/
// Windows version of powerdevil's "Power & Battery" applet: same popup
// (power profile slider, battery row, sleep blocking switch), backed by the
// Windows power APIs (org.kde.plasma.private.windows). Strings use
// powerdevil's translation domain so its catalog translates them.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

import org.kde.plasma.private.windows

PlasmoidItem {
    id: batterymonitor

    readonly property string domain: "plasma_applet_org.kde.plasma.battery"

    BatteryController {
        id: batteryControl
    }

    readonly property bool inPanel: [
        PlasmaCore.Types.TopEdge,
        PlasmaCore.Types.RightEdge,
        PlasmaCore.Types.BottomEdge,
        PlasmaCore.Types.LeftEdge,
    ].includes(Plasmoid.location)
    readonly property bool compactInPanel: inPanel && !!compactRepresentationItem?.visible

    readonly property bool isInDefaultPowerProfile: !batteryControl.powerModeAvailable || batteryControl.powerMode === BatteryController.Balanced
    readonly property bool isSomehowFullyCharged: batteryControl.pluggedIn && batteryControl.chargeState === BatteryController.FullyCharged

    function formatDuration(minutes: int): string {
        const h = Math.floor(minutes / 60);
        const m = minutes % 60;
        return h + ":" + (m < 10 ? "0" + m : m);
    }

    switchWidth: Kirigami.Units.gridUnit * 10
    switchHeight: Kirigami.Units.gridUnit * 10

    Plasmoid.title: batteryControl.hasBattery ? i18nd(domain, "Power & Battery") : i18nd(domain, "Power Management")

    Plasmoid.status: {
        if (batteryControl.sleepInhibited || !isInDefaultPowerProfile) {
            return PlasmaCore.Types.ActiveStatus;
        }
        if (batteryControl.hasBattery && (batteryControl.chargeState === BatteryController.Discharging || batteryControl.chargeState === BatteryController.Charging)) {
            return PlasmaCore.Types.ActiveStatus;
        }
        return PlasmaCore.Types.PassiveStatus;
    }

    toolTipMainText: {
        if (!batteryControl.hasBattery) {
            return Plasmoid.title;
        } else if (isSomehowFullyCharged) {
            return i18nd(domain, "Fully Charged");
        }
        const percent = batteryControl.percent;
        if (batteryControl.pluggedIn) {
            if (batteryControl.chargeState === BatteryController.NoCharge) {
                return i18nd(domain, "Battery at %1%, not Charging", percent);
            } else if (batteryControl.chargeState === BatteryController.Charging) {
                return i18nd(domain, "Battery at %1%, Charging", percent);
            }
        }
        return i18nd(domain, "Battery at %1%", percent);
    }

    toolTipSubText: {
        const parts = [];

        if (!batteryControl.hasBattery) {
            parts.push(i18nd(domain, "No Batteries Available"));
        } else if (batteryControl.remainingMinutes > 0) {
            const remaining = formatDuration(batteryControl.remainingMinutes);
            if (batteryControl.chargeState === BatteryController.Charging) {
                parts.push(i18ndc(domain, "time until fully charged - HH:MM", "%1 until fully charged", remaining));
            } else if (batteryControl.chargeState === BatteryController.Discharging) {
                parts.push(i18ndc(domain, "remaining time left of battery usage - HH:MM", "%1 remaining", remaining));
            }
        } else if (batteryControl.chargeState === BatteryController.NoCharge && !isSomehowFullyCharged) {
            parts.push(i18nd(domain, "Not charging"));
        }

        if (batteryControl.sleepInhibited) {
            parts.push(i18nd(domain, "Automatic sleep and screen locking are disabled; middle-click to re-enable"));
        } else {
            parts.push(i18nd(domain, "Middle-click to disable automatic sleep and screen locking"));
        }

        if (batteryControl.powerModeAvailable) {
            if (batteryControl.powerMode === BatteryController.Performance) {
                parts.push(i18nd(domain, "System is in Performance mode; scroll to change"));
            } else if (batteryControl.powerMode === BatteryController.Efficiency) {
                parts.push(i18nd(domain, "System is in Power Save mode; scroll to change"));
            } else if (batteryControl.powerMode === BatteryController.Balanced) {
                parts.push(i18nd(domain, "System is in Balanced Power mode; scroll to change"));
            }
        }

        return parts.join("\n");
    }

    Plasmoid.icon: batteryControl.hasBattery ? batteryControl.iconName : "speedometer"

    compactRepresentation: MouseArea {
        id: compact

        property bool wasExpanded: false

        Layout.minimumWidth: height
        Layout.minimumHeight: width

        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        Accessible.name: Plasmoid.title
        Accessible.role: Accessible.Button

        onPressed: wasExpanded = batterymonitor.expanded
        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton) {
                batteryControl.sleepInhibited = !batteryControl.sleepInhibited;
            } else {
                batterymonitor.expanded = !wasExpanded;
            }
        }
        // Scroll through Power Save / Balanced / Performance, as upstream.
        onWheel: wheel => {
            if (!batteryControl.powerModeAvailable || batteryControl.powerMode < 0) {
                return;
            }
            const delta = (wheel.inverted ? -1 : 1) * (wheel.angleDelta.y ? wheel.angleDelta.y : -wheel.angleDelta.x);
            const steps = Math.round(delta / 120);
            batteryControl.powerMode = Math.max(0, Math.min(2, batteryControl.powerMode + steps));
        }

        Kirigami.Icon {
            anchors.fill: parent
            active: compact.containsMouse
            // Manual inhibition while not on battery shows the inhibit icon (as upstream).
            source: batteryControl.sleepInhibited && batteryControl.chargeState !== BatteryController.Discharging
                ? "system-suspend-inhibited-symbolic"
                : Plasmoid.icon
        }
    }

    fullRepresentation: PlasmaExtras.Representation {
        id: dialog

        Layout.minimumWidth: (batterymonitor.inPanel && !batterymonitor.compactInPanel) ? -1 : Kirigami.Units.gridUnit * 10
        Layout.maximumWidth: Kirigami.Units.gridUnit * 80
        Layout.preferredWidth: Kirigami.Units.gridUnit * 20

        Layout.minimumHeight: (batterymonitor.inPanel && !batterymonitor.compactInPanel) ? -1 : Kirigami.Units.gridUnit * 10
        Layout.maximumHeight: Kirigami.Units.gridUnit * 40
        Layout.preferredHeight: (batterymonitor.inPanel && !batterymonitor.compactInPanel) ? -1 : implicitHeight

        collapseMarginsHint: true

        contentItem: PlasmaComponents3.ScrollView {
            id: scrollView
            focus: false
            PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

            contentItem: Flickable {
                contentHeight: column.implicitHeight
                clip: true

                ColumnLayout {
                    id: column
                    width: scrollView.availableWidth
                    spacing: Kirigami.Units.smallSpacing * 2

                    PowerProfileItem {
                        Layout.fillWidth: true
                        battery: batteryControl
                    }

                    BatteryItem {
                        Layout.fillWidth: true
                        visible: batteryControl.hasBattery
                        battery: batteryControl
                    }

                    InhibitionItem {
                        Layout.fillWidth: true
                        battery: batteryControl
                    }
                }
            }
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Open Windows Power Options…")
            icon.name: "preferences-system-power-management"
            onTriggered: Qt.openUrlExternally("file:///C:/Windows/System32/powercfg.cpl")
        }
    ]

    PlasmaCore.Action {
        id: configureAction
        text: i18nd(domain, "&Configure Power Management…")
        icon.name: "configure"
        onTriggered: Qt.openUrlExternally("ms-settings:powersleep")
    }

    Component.onCompleted: {
        Plasmoid.setInternalAction("configure", configureAction);
    }
}
