/*
 *   SPDX-FileCopyrightText: 2021 Kai Uwe Broulik <kde@broulik.de>
 *   SPDX-FileCopyrightText: 2021 David Redondo <kde@david-redondo.de>
 *   SPDX-FileCopyrightText: 2026 Plasma Windows contributors
 *
 *   SPDX-License-Identifier: LGPL-2.0-or-later
 */
// powerdevil's PowerProfileItem.qml, driven by the Windows power mode
// (Settings > System > Power > Power mode) instead of power-profiles-daemon.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

import org.kde.plasma.private.windows

PlasmaComponents3.ItemDelegate {
    id: root

    readonly property string domain: "plasma_applet_org.kde.plasma.battery"

    required property BatteryController battery
    readonly property bool profilesAvailable: battery.powerModeAvailable

    // Index on the slider = BatteryController.PowerMode value.
    readonly property var profileLabels: [
        i18nd(domain, "Power Save"),
        i18nd(domain, "Balanced"),
        i18nd(domain, "Performance"),
    ]

    property alias slider: slider

    background.visible: highlighted
    highlighted: activeFocus
    hoverEnabled: false
    text: i18nd(domain, "Power Profile")

    Accessible.ignored: true
    Keys.forwardTo: [slider]

    contentItem: GridLayout {
        id: grid
        columns: 4
        columnSpacing: 0
        rows: 3
        rowSpacing: Kirigami.Units.smallSpacing

        Kirigami.Icon {
            source: "speedometer"
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: Kirigami.Units.iconSizes.medium
            Layout.preferredHeight: Kirigami.Units.iconSizes.medium
            Layout.rightMargin: Kirigami.Units.gridUnit
            Layout.rowSpan: grid.rows
        }

        PlasmaComponents3.Label {
            Layout.fillWidth: true
            Layout.columnSpan: grid.columns - 2
            elide: Text.ElideRight
            text: root.text
            textFormat: Text.PlainText
            Accessible.ignored: true
        }

        PlasmaComponents3.Label {
            id: activeProfileLabel
            Layout.alignment: Qt.AlignRight
            text: root.profilesAvailable && root.battery.powerMode >= 0
                ? root.profileLabels[root.battery.powerMode]
                : i18ndc(root.domain, "Power profile", "Not available")
            textFormat: Text.PlainText
            enabled: root.profilesAvailable
        }

        PlasmaComponents3.Slider {
            id: slider
            visible: root.profilesAvailable
            Layout.columnSpan: grid.columns - 1
            Layout.fillWidth: true

            activeFocusOnTab: false
            from: 0
            to: 2
            stepSize: 1
            value: root.battery.powerMode
            snapMode: PlasmaComponents3.Slider.SnapAlways

            Accessible.name: root.text
            Accessible.description: activeProfileLabel.text
            Accessible.onPressAction: moved()

            onMoved: root.battery.powerMode = value

            Connections {
                target: root.battery
                function onPowerModeChanged() {
                    slider.value = root.battery.powerMode;
                }
            }
        }

        Kirigami.Icon {
            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
            Layout.alignment: Qt.AlignLeft
            visible: root.profilesAvailable
            source: "battery-profile-powersave-symbolic"

            HoverHandler {
                id: powersaveIconHover
            }

            PlasmaComponents3.ToolTip {
                text: root.profileLabels[0]
                visible: powersaveIconHover.hovered
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.columnSpan: grid.columns - 3
            visible: root.profilesAvailable
        }

        Kirigami.Icon {
            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
            Layout.alignment: Qt.AlignRight
            visible: root.profilesAvailable
            source: "battery-profile-performance-symbolic"

            HoverHandler {
                id: performanceIconHover
            }

            PlasmaComponents3.ToolTip {
                text: root.profileLabels[2]
                visible: performanceIconHover.hovered
            }
        }

        PlasmaComponents3.Label {
            visible: !root.profilesAvailable
            text: i18nd(root.domain, "Power profiles are not supported on your device.")
            textFormat: Text.PlainText
            opacity: 0.75
            font: Kirigami.Theme.smallFont
            wrapMode: Text.Wrap
            Layout.fillWidth: true
            Layout.columnSpan: grid.columns - 1
        }
    }
}
