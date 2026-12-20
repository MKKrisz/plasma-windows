/*
    SPDX-FileCopyrightText: 2012-2013 Daniel Nicoletti <dantti12@gmail.com>
    SPDX-FileCopyrightText: 2013, 2015 Kai Uwe Broulik <kde@privat.broulik.de>
    SPDX-FileCopyrightText: 2024 Natalie Clarius <natalie.clarius@kde.org>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.0-or-later
*/
// powerdevil's InhibitionItem.qml, reduced to the manual switch: Windows
// does not tell a normal user which apps block sleep (powercfg /requests
// needs admin rights).

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

import org.kde.plasma.private.windows

PlasmaComponents3.ItemDelegate {
    id: root

    readonly property string domain: "plasma_applet_org.kde.plasma.battery"

    required property BatteryController battery

    background.visible: highlighted
    highlighted: activeFocus
    hoverEnabled: false
    text: i18ndc(domain, "@title:group", "Sleep and Screen Locking after Inactivity")

    contentItem: RowLayout {
        spacing: Kirigami.Units.gridUnit

        Kirigami.Icon {
            source: root.battery.sleepInhibited ? "system-suspend-inhibited" : "system-suspend-uninhibited"
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: Kirigami.Units.iconSizes.medium
            Layout.preferredHeight: Kirigami.Units.iconSizes.medium
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents3.Switch {
                id: inhibitionSwitch
                Layout.fillWidth: true
                text: i18ndc(root.domain, "@action:button Block sleep and screen locking after inactivity", "Manually Block Sleep and Screen Locking")
                checked: root.battery.sleepInhibited
                onToggled: root.battery.sleepInhibited = checked
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        click();
                    }
                }
                Connections {
                    target: root.battery
                    function onSleepInhibitedChanged() {
                        inhibitionSwitch.checked = root.battery.sleepInhibited;
                    }
                }
            }

            InhibitionHint {
                Layout.fillWidth: true
                iconSource: "dialog-warning"
                visible: root.battery.sleepInhibited
                text: i18ndc(root.domain, "@label corresponding to Manually Block Sleep and Screen Locking toggle", "This will result in higher energy consumption.")
            }
        }
    }
}
