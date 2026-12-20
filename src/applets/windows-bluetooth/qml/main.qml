/*
    SPDX-FileCopyrightText: 2013-2014 Jan Grulich <jgrulich@redhat.com>
    SPDX-FileCopyrightText: 2014-2015 David Rosca <nowrep@gmail.com>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
// Windows version of bluedevil's Bluetooth applet: Bluetooth switch, paired
// devices grouped into Connected / Available. Backed by
// Windows.Devices.Radios and the device enumeration API instead of BlueZ.
// Strings use bluedevil's translation domain.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

import org.kde.plasma.private.windowsnet

PlasmoidItem {
    id: main

    readonly property string domain: "plasma_applet_org.kde.plasma.bluetooth"

    BluetoothController {
        id: bluetooth
    }

    switchWidth: Kirigami.Units.gridUnit * 15
    switchHeight: Kirigami.Units.gridUnit * 10

    Plasmoid.title: i18nd(domain, "Bluetooth")
    Plasmoid.icon: bluetooth.iconName
    // Like bluedevil: hidden in the tray's extra items when there is no
    // adapter, active while something is connected.
    Plasmoid.status: {
        if (bluetooth.ready && !bluetooth.available) {
            return PlasmaCore.Types.HiddenStatus;
        }
        return bluetooth.connectedCount > 0 ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.PassiveStatus;
    }

    toolTipMainText: i18nd(domain, "Bluetooth")
    toolTipSubText: {
        if (!bluetooth.available) {
            return i18nd(domain, "No adapters available");
        }
        if (!bluetooth.enabled) {
            return i18nd(domain, "Bluetooth is disabled");
        }
        if (bluetooth.connectedCount === 0) {
            return i18nd(domain, "No connected devices");
        }
        if (bluetooth.connectedCount === 1) {
            return i18nd(domain, "%1 connected", bluetooth.connectedNames);
        }
        return i18ndp(domain, "%1 connected device", "%1 connected devices", bluetooth.connectedCount);
    }

    compactRepresentation: MouseArea {
        property bool wasExpanded: false

        Layout.minimumWidth: height
        Layout.minimumHeight: width

        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onPressed: mouse => {
            if (mouse.button === Qt.LeftButton) {
                wasExpanded = main.expanded;
            }
        }
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                main.expanded = !wasExpanded;
            } else if (mouse.button === Qt.MiddleButton && bluetooth.available && !bluetooth.hardwareBlocked) {
                // bluedevil: middle-click toggles Bluetooth.
                bluetooth.enabled = !bluetooth.enabled;
            }
        }

        Kirigami.Icon {
            anchors.fill: parent
            source: Plasmoid.icon
            active: parent.containsMouse
        }
    }

    fullRepresentation: PlasmaExtras.Representation {
        id: fullRep

        Layout.minimumWidth: Kirigami.Units.gridUnit * 18
        Layout.minimumHeight: Kirigami.Units.gridUnit * 14
        Layout.preferredWidth: Kirigami.Units.gridUnit * 22
        Layout.preferredHeight: Kirigami.Units.gridUnit * 20

        collapseMarginsHint: true

        header: PlasmaExtras.PlasmoidHeading {
            visible: bluetooth.available

            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents3.Switch {
                    id: onSwitch
                    text: i18nd(main.domain, "Enable")
                    enabled: !bluetooth.hardwareBlocked
                    checked: bluetooth.enabled
                    onToggled: bluetooth.enabled = checked
                }

                Item {
                    Layout.fillWidth: true
                }

                PlasmaComponents3.ToolButton {
                    id: pairButton
                    visible: bluetooth.enabled
                    icon.name: "list-add-symbolic"
                    text: i18nd(main.domain, "Pair Device…")
                    onClicked: Qt.openUrlExternally("ms-settings-connectabledevices:devicediscovery")
                    PlasmaComponents3.ToolTip {
                        text: pairButton.text
                    }
                }

                PlasmaComponents3.ToolButton {
                    id: configureButton
                    icon.name: "configure"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: i18nd(main.domain, "Configure &Bluetooth…").replace("&", "")
                    onClicked: Qt.openUrlExternally("ms-settings:bluetooth")
                    PlasmaComponents3.ToolTip {
                        text: configureButton.text
                    }
                }
            }
        }

        contentItem: PlasmaComponents3.ScrollView {
            id: scrollView
            PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

            contentItem: ListView {
                id: deviceView

                clip: true
                model: bluetooth.enabled ? bluetooth.devices : null
                currentIndex: -1
                boundsBehavior: Flickable.StopAtBounds
                highlight: PlasmaExtras.Highlight {}
                highlightMoveDuration: Kirigami.Units.shortDuration
                highlightResizeVelocity: 1
                keyNavigationEnabled: true
                spacing: Kirigami.Units.smallSpacing

                topMargin: Kirigami.Units.largeSpacing
                bottomMargin: Kirigami.Units.largeSpacing
                leftMargin: Kirigami.Units.largeSpacing
                rightMargin: Kirigami.Units.largeSpacing

                section.property: "Connected"
                section.delegate: PlasmaExtras.ListSectionHeader {
                    required property string section
                    width: ListView.view.width - Kirigami.Units.largeSpacing * 2
                    text: section === "true" ? i18nd(main.domain, "Connected") : i18nd(main.domain, "Available")
                }

                delegate: DeviceItem {
                    width: ListView.view.width - Kirigami.Units.largeSpacing * 2
                }

                Loader {
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    active: deviceView.count === 0
                    visible: active
                    sourceComponent: PlasmaExtras.PlaceholderMessage {
                        iconName: !bluetooth.available || !bluetooth.enabled ? "network-bluetooth-inactive" : "network-bluetooth"
                        text: {
                            if (!bluetooth.available) {
                                return i18nd(main.domain, "No Bluetooth adapters available");
                            }
                            if (!bluetooth.enabled) {
                                return i18nd(main.domain, "Bluetooth is disabled");
                            }
                            return i18nd(main.domain, "No devices paired");
                        }
                        helpfulAction: {
                            if (!bluetooth.available) {
                                return null;
                            }
                            if (!bluetooth.enabled) {
                                return bluetooth.hardwareBlocked ? null : enableAction;
                            }
                            return pairAction;
                        }
                    }
                }
            }

            Kirigami.Action {
                id: enableAction
                icon.name: "preferences-system-bluetooth"
                text: i18nd(main.domain, "Enable")
                onTriggered: bluetooth.enabled = true
            }

            Kirigami.Action {
                id: pairAction
                icon.name: "list-add-symbolic"
                text: i18nd(main.domain, "Pair Device…")
                onTriggered: Qt.openUrlExternally("ms-settings-connectabledevices:devicediscovery")
            }
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18nd(main.domain, "Enable Bluetooth")
            icon.name: "preferences-system-bluetooth"
            checkable: true
            checked: bluetooth.enabled
            visible: bluetooth.available
            enabled: !bluetooth.hardwareBlocked
            onTriggered: bluetooth.enabled = !bluetooth.enabled
        }
    ]

    PlasmaCore.Action {
        id: configureAction
        text: i18nd(main.domain, "Configure &Bluetooth…")
        icon.name: "configure"
        onTriggered: Qt.openUrlExternally("ms-settings:bluetooth")
    }

    Component.onCompleted: {
        Plasmoid.setInternalAction("configure", configureAction);
    }
}
