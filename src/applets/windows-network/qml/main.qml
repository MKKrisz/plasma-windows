/*
    SPDX-FileCopyrightText: 2013-2017 Jan Grulich <jgrulich@redhat.com>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
// Windows version of plasma-nm's "Networks" applet. Same layout (toolbar
// with Wi-Fi switch and search, then the list of connections), backed by
// the Native Wifi API and Windows.Devices.Radios instead of NetworkManager.
// Networks without a saved profile open the Windows Wi-Fi flyout, where
// Windows asks for the password. Strings use plasma-nm's translation domain.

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

    readonly property string domain: "plasma_applet_org.kde.plasma.networkmanagement"

    readonly property bool inPanel: [
        PlasmaCore.Types.TopEdge,
        PlasmaCore.Types.RightEdge,
        PlasmaCore.Types.BottomEdge,
        PlasmaCore.Types.LeftEdge,
    ].includes(Plasmoid.location)

    NetworkController {
        id: network
        active: main.expanded
    }

    readonly property bool limited: network.connectivity === NetworkController.LocalOnly

    switchWidth: Kirigami.Units.gridUnit * 10
    switchHeight: Kirigami.Units.gridUnit * 10

    Plasmoid.title: i18nd(domain, "Networks")
    Plasmoid.icon: network.iconName
    Plasmoid.status: PlasmaCore.Types.ActiveStatus

    toolTipMainText: i18nd(domain, "Networks")
    toolTipSubText: {
        const lines = [];
        if (network.wiredConnected) {
            lines.push(i18nd(domain, "%1: %2", network.wiredName, i18nd(domain, "Connected")));
        }
        if (network.wifiConnected) {
            lines.push(i18nd(domain, "%1: %2", network.wifiSsid || i18nd(domain, "Wi-Fi"), i18nd(domain, "Connected")));
        } else if (network.wifiConnecting) {
            lines.push(i18nd(domain, "%1: %2", network.wifiSsid || i18nd(domain, "Wi-Fi"), i18nd(domain, "Connecting")));
        }
        if (lines.length === 0) {
            return network.wifiAvailable && !network.wifiEnabled ? i18nd(domain, "Wi-Fi is disabled") : i18nd(domain, "Disconnected");
        }
        if (main.limited) {
            lines.push(i18n("No internet access"));
        }
        return lines.join("\n");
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
            } else if (mouse.button === Qt.MiddleButton && network.wifiAvailable && !network.wifiHardwareBlocked) {
                // plasma-nm: middle-click toggles Wi-Fi.
                network.wifiEnabled = !network.wifiEnabled;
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
        Layout.minimumHeight: Kirigami.Units.gridUnit * 18
        Layout.preferredWidth: Kirigami.Units.gridUnit * 24
        Layout.preferredHeight: Kirigami.Units.gridUnit * 24

        collapseMarginsHint: true

        header: PlasmaExtras.PlasmoidHeading {
            focus: true

            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents3.Switch {
                    id: wifiSwitch
                    visible: network.wifiAvailable
                    enabled: !network.wifiHardwareBlocked
                    checked: network.wifiEnabled
                    text: i18nd(main.domain, "Wi-Fi")
                    icon.name: checked ? "network-wireless-on" : "network-wireless-off"
                    onToggled: network.wifiEnabled = checked

                    PlasmaComponents3.ToolTip {
                        text: network.wifiHardwareBlocked ? i18n("Wi-Fi is switched off with a hardware switch") : (wifiSwitch.checked ? i18nd(main.domain, "Disable Wi-Fi") : i18nd(main.domain, "Enable Wi-Fi"))
                    }
                }

                PlasmaComponents3.ToolButton {
                    id: airplaneButton
                    icon.name: "network-flightmode-on"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: i18nd(main.domain, "Airplane mode")
                    onClicked: Qt.openUrlExternally("ms-settings:network-airplanemode")
                    PlasmaComponents3.ToolTip {
                        text: airplaneButton.text
                    }
                }

                Item {
                    Layout.fillWidth: true
                }

                PlasmaExtras.SearchField {
                    id: searchField
                    Layout.fillWidth: true
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 12
                    visible: network.wifiEnabled
                    focus: true
                    onTextChanged: network.filterText = text
                }

                PlasmaComponents3.ToolButton {
                    id: configureButton
                    icon.name: "configure"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: i18nd(main.domain, "Configure network connections…")
                    onClicked: Qt.openUrlExternally("ms-settings:network-status")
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
                id: connectionView

                clip: true
                model: network.networks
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

                // Windows 11 24H2+ only gives Wi-Fi names to desktop apps
                // that may use the location.
                header: Kirigami.InlineMessage {
                    width: ListView.view ? ListView.view.width - Kirigami.Units.largeSpacing * 2 : implicitWidth
                    visible: network.locationDenied && network.wifiEnabled
                    height: visible ? implicitHeight : 0
                    type: Kirigami.MessageType.Information
                    text: i18n("Windows only shows Wi-Fi networks to apps that may use your location. Allow location access for desktop apps to see them here.")
                    actions: [
                        Kirigami.Action {
                            text: i18n("Location Settings…")
                            icon.name: "configure"
                            onTriggered: Qt.openUrlExternally("ms-settings:privacy-location")
                        }
                    ]
                }

                delegate: ConnectionItem {
                    // ExpandableListItem moves the highlight with 'index'.
                    required index
                    required property var model
                    width: ListView.view.width - Kirigami.Units.largeSpacing * 2
                    controller: network
                    wired: model.Wired
                    name: model.Ssid
                    iconName: model.IconName
                    connected: model.Connected
                    connecting: model.Connecting
                    saved: model.Saved
                    secured: model.Secured
                    signal: model.Signal
                    download: model.Wired ? network.wiredDownload : (model.Connected ? network.wifiDownload : 0)
                    upload: model.Wired ? network.wiredUpload : (model.Connected ? network.wifiUpload : 0)
                }

                Loader {
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    active: connectionView.count === 0 && !(network.locationDenied && network.wifiEnabled)
                    visible: active
                    sourceComponent: PlasmaExtras.PlaceholderMessage {
                        iconName: network.wifiAvailable && !network.wifiEnabled ? "network-wireless-off" : "edit-none"
                        text: {
                            if (searchField.text.length > 0) {
                                return i18nd(main.domain, "No matches");
                            }
                            if (network.wifiAvailable && !network.wifiEnabled) {
                                return i18nd(main.domain, "Wi-Fi is disabled");
                            }
                            return i18nd(main.domain, "No available connections");
                        }
                        helpfulAction: network.wifiAvailable && !network.wifiEnabled && !network.wifiHardwareBlocked ? enableWifiAction : null
                    }
                }
            }

            Kirigami.Action {
                id: enableWifiAction
                icon.name: "network-wireless-on"
                text: i18nd(main.domain, "Enable Wi-Fi")
                onTriggered: network.wifiEnabled = true
            }
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18nd(main.domain, "Enable Wi-Fi")
            icon.name: "network-wireless-on"
            checkable: true
            checked: network.wifiEnabled
            visible: network.wifiAvailable
            enabled: !network.wifiHardwareBlocked
            onTriggered: network.wifiEnabled = !network.wifiEnabled
        },
        PlasmaCore.Action {
            text: i18n("Open Wi-Fi Quick Settings")
            icon.name: "network-wireless"
            onTriggered: Qt.openUrlExternally("ms-availablenetworks:")
        }
    ]

    PlasmaCore.Action {
        id: configureAction
        text: i18nd(main.domain, "&Configure Network Connections…")
        icon.name: "configure"
        onTriggered: Qt.openUrlExternally("ms-settings:network-status")
    }

    Component.onCompleted: {
        Plasmoid.setInternalAction("configure", configureAction);
    }
}
