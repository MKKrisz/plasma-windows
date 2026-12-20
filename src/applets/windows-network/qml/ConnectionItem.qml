/*
    SPDX-FileCopyrightText: 2013-2017 Jan Grulich <jgrulich@redhat.com>
    SPDX-FileCopyrightText: 2020 Nate Graham <nate@kde.org>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
// One row of the network list, laid out like plasma-nm's ConnectionItem.qml
// (ExpandableListItem: icon, name, status line, Connect/Disconnect button,
// details when expanded). Data comes from NetworkController.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.ExpandableListItem {
    id: connectionItem

    readonly property string domain: "plasma_applet_org.kde.plasma.networkmanagement"

    property var controller: null
    property bool wired: false
    property string name: ""
    property string iconName: ""
    property bool connected: false
    property bool connecting: false
    property bool saved: false
    property bool secured: false
    property int signal: 0
    property real download: 0
    property real upload: 0

    icon: iconName
    title: name
    isBusy: connecting
    isDefault: connected
    showDefaultActionButtonWhenBusy: true

    subtitle: {
        if (connecting) {
            return i18nd(domain, "Connecting");
        }
        if (connected) {
            // Same text as plasma-nm (plain arrows, no "Connected,").
            return i18ndc(domain, "Download and upload rates in some unit per second", "↓ %1/s, ↑ %2/s", controller.formatSpeed(download), controller.formatSpeed(upload));
        }
        if (saved) {
            return "";
        }
        return secured ? "" : i18nd(domain, "Unsecured");
    }

    defaultActionButtonAction: wired ? null : (connected || connecting ? disconnectAction : connectAction)

    Kirigami.Action {
        id: connectAction
        icon.name: "network-connect"
        text: i18nd(connectionItem.domain, "Connect")
        onTriggered: connectionItem.controller.connectToNetwork(connectionItem.name)
    }

    Kirigami.Action {
        id: disconnectAction
        icon.name: "network-disconnect"
        text: i18nd(connectionItem.domain, "Disconnect")
        onTriggered: connectionItem.controller.disconnectWifi()
    }

    contextualActions: [
        Kirigami.Action {
            icon.name: "configure"
            text: i18nd(connectionItem.domain, "Configure…")
            onTriggered: Qt.openUrlExternally(connectionItem.wired ? "ms-settings:network-ethernet" : "ms-settings:network-wifi")
        }
    ]

    customExpandedViewContent: connected ? detailsComponent : null

    Component {
        id: detailsComponent

        GridLayout {
            columns: 2
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: 0

            PlasmaComponents3.Label {
                Layout.alignment: Qt.AlignRight
                visible: !connectionItem.wired
                opacity: 0.7
                text: i18nd(connectionItem.domain, "Signal strength:")
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                visible: !connectionItem.wired
                text: i18nd(connectionItem.domain, "%1%", connectionItem.signal)
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                Layout.alignment: Qt.AlignRight
                opacity: 0.7
                text: i18nd(connectionItem.domain, "Download")
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                text: connectionItem.controller.formatSpeed(connectionItem.download) + "/s"
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                Layout.alignment: Qt.AlignRight
                opacity: 0.7
                text: i18nd(connectionItem.domain, "Upload")
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                text: connectionItem.controller.formatSpeed(connectionItem.upload) + "/s"
                textFormat: Text.PlainText
            }
        }
    }
}
