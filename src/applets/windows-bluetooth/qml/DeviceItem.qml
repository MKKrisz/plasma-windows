/*
    SPDX-FileCopyrightText: 2013-2014 Jan Grulich <jgrulich@redhat.com>
    SPDX-FileCopyrightText: 2014-2015 David Rosca <nowrep@gmail.com>
    SPDX-FileCopyrightText: 2020 Nate Graham <nate@kde.org>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
// One paired device, laid out like bluedevil's DeviceItem.qml. Windows has
// no public API to connect an arbitrary paired device, so Connect and
// Disconnect open Windows' Bluetooth quick settings, where it is one click.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.ExpandableListItem {
    id: deviceItem

    readonly property string domain: "plasma_applet_org.kde.plasma.bluetooth"

    // ExpandableListItem uses its own 'index' property to move the list
    // highlight, so the view must fill it in (bluedevil does the same).
    required index
    required property var model

    icon: model.IconName
    title: model.Name
    isDefault: model.Connected
    subtitle: {
        const type = typeLabel(model.DeviceType);
        if (model.Connected) {
            return type ? i18nd(domain, "%1 · %2", type, i18nd(domain, "Connected")) : i18nd(domain, "Connected");
        }
        return type;
    }

    function typeLabel(type: string): string {
        switch (type) {
        case "headset":
            return i18nd(domain, "Headset");
        case "headphones":
            return i18nd(domain, "Headphones");
        case "audiovideo":
            return i18nd(domain, "Audio device");
        case "keyboard":
            return i18nd(domain, "Keyboard");
        case "mouse":
            return i18nd(domain, "Mouse");
        case "joypad":
            return i18nd(domain, "Joypad");
        case "tablet":
            return i18nd(domain, "Graphics Tablet");
        case "peripheral":
            return i18nd(domain, "Input device");
        case "phone":
            return i18nd(domain, "Phone");
        case "computer":
            return i18nd(domain, "Computer");
        case "network":
            return i18nd(domain, "Network");
        case "camera":
            return i18nd(domain, "Camera");
        case "printer":
            return i18nd(domain, "Printer");
        case "imaging":
            return i18nd(domain, "Imaging");
        case "wearable":
            return i18nd(domain, "Wearable");
        case "toy":
            return i18nd(domain, "Toy");
        case "health":
            return i18nd(domain, "Health");
        }
        return "";
    }

    function openBluetoothFlyout(): void {
        // Windows 11 quick settings, Bluetooth page; Settings as fallback.
        if (!Qt.openUrlExternally("ms-actioncenter:controlcenter/bluetooth")) {
            Qt.openUrlExternally("ms-settings:bluetooth");
        }
    }

    defaultActionButtonAction: Kirigami.Action {
        icon.name: model.Connected ? "network-disconnect-symbolic" : "network-connect-symbolic"
        text: model.Connected ? i18nd(deviceItem.domain, "Disconnect") : i18nd(deviceItem.domain, "Connect")
        onTriggered: deviceItem.openBluetoothFlyout()
    }

    contextualActions: [
        Kirigami.Action {
            icon.name: "configure"
            text: i18nd(deviceItem.domain, "Configure Device…")
            onTriggered: Qt.openUrlExternally("ms-settings:bluetooth")
        }
    ]

    customExpandedViewContent: Component {
        GridLayout {
            columns: 2
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: 0

            PlasmaComponents3.Label {
                Layout.alignment: Qt.AlignRight
                opacity: 0.7
                visible: model.Address.length > 0
                text: i18nd(deviceItem.domain, "Address:")
                textFormat: Text.PlainText
            }
            PlasmaComponents3.Label {
                visible: model.Address.length > 0
                text: model.Address
                textFormat: Text.PlainText
            }
        }
    }
}
