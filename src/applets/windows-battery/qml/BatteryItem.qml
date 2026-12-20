/*
    SPDX-FileCopyrightText: 2012-2013 Daniel Nicoletti <dantti12@gmail.com>
    SPDX-FileCopyrightText: 2013-2015 Kai Uwe Broulik <kde@privat.broulik.de>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: LGPL-2.0-or-later
*/
// powerdevil's BatteryItem.qml for the Windows battery (one combined row,
// as Windows reports one system battery level).

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

import org.kde.plasma.private.windows

PlasmaComponents3.ItemDelegate {
    id: root

    readonly property string domain: "plasma_applet_org.kde.plasma.battery"

    required property BatteryController battery

    readonly property int health: battery.healthPercent
    readonly property bool isBroken: health > 0 && health < 50

    // Used to line the labels up like they are next to a slider (as upstream).
    property PlasmaComponents3.Slider matchHeightOfSlider: PlasmaComponents3.Slider {}
    readonly property real extraMargin: Math.max(0, Math.floor((matchHeightOfSlider.height - chargeBar.height) / 2))

    // "4:54" like KCoreAddons.Format.formatDuration(..., HideSeconds)
    function formatDuration(minutes: int): string {
        const h = Math.floor(minutes / 60);
        const m = minutes % 60;
        return h + ":" + (m < 10 ? "0" + m : m);
    }

    background.visible: highlighted
    highlighted: activeFocus
    hoverEnabled: false
    text: i18nd(domain, "Battery")

    Accessible.description: `${stateLabel.text} ${percentLabel.text}`

    contentItem: RowLayout {
        spacing: Kirigami.Units.gridUnit

        Kirigami.Icon {
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: Kirigami.Units.iconSizes.medium
            Layout.preferredHeight: Kirigami.Units.iconSizes.medium
            source: root.battery.iconName
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 0

            RowLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: root.text
                    textFormat: Text.PlainText
                }

                PlasmaComponents3.Label {
                    id: stateLabel
                    text: {
                        switch (root.battery.chargeState) {
                        case BatteryController.Charging:
                            return i18nd(root.domain, "Charging");
                        case BatteryController.Discharging:
                            return i18nd(root.domain, "Discharging");
                        case BatteryController.FullyCharged:
                            return i18nd(root.domain, "Fully Charged");
                        default:
                            return i18nd(root.domain, "Not Charging");
                        }
                    }
                    textFormat: Text.PlainText
                    opacity: 0.75
                }

                PlasmaComponents3.Label {
                    id: percentLabel
                    horizontalAlignment: Text.AlignRight
                    text: i18ndc(root.domain, "Placeholder is battery percentage", "%1%", root.battery.percent)
                    textFormat: Text.PlainText
                }
            }

            PlasmaComponents3.ProgressBar {
                id: chargeBar

                Layout.fillWidth: true
                Layout.topMargin: root.extraMargin
                Layout.bottomMargin: root.extraMargin

                from: 0
                to: 100
                value: root.battery.percent
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing

                columns: 2
                columnSpacing: Kirigami.Units.smallSpacing
                rowSpacing: 0

                component LeftLabel : PlasmaComponents3.Label {
                    horizontalAlignment: Text.AlignLeft
                    Layout.fillWidth: true
                    font: Kirigami.Theme.smallFont
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    opacity: 0.75
                }
                component RightLabel : PlasmaComponents3.Label {
                    Layout.alignment: Qt.AlignRight
                    Layout.fillWidth: false
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                    textFormat: Text.PlainText
                }

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    Layout.columnSpan: 2
                    text: root.isBroken
                        ? i18nd(root.domain, "This battery's health is at only %1% and it should be replaced. Contact the manufacturer.", root.health)
                        : ""
                    textFormat: Text.PlainText
                    font: Kirigami.Theme.smallFont
                    color: Kirigami.Theme.neutralTextColor
                    visible: root.isBroken
                    wrapMode: Text.WordWrap
                }

                readonly property bool remainingTimeRowVisible: root.battery.remainingMinutes > 0
                    && [BatteryController.Discharging, BatteryController.Charging].includes(root.battery.chargeState)
                readonly property bool isEstimatingRemainingTime: root.battery.remainingMinutes < 0
                    && root.battery.chargeState === BatteryController.Discharging

                LeftLabel {
                    text: root.battery.chargeState === BatteryController.Charging
                        ? i18nd(root.domain, "Time To Full:")
                        : i18nd(root.domain, "Remaining Time:")
                    visible: parent.remainingTimeRowVisible || parent.isEstimatingRemainingTime
                }

                RightLabel {
                    text: parent.isEstimatingRemainingTime ? i18ndc(root.domain, "@info", "Estimating…")
                        : root.formatDuration(root.battery.remainingMinutes)
                    visible: parent.remainingTimeRowVisible || parent.isEstimatingRemainingTime
                }

                LeftLabel {
                    text: i18nd(root.domain, "Battery Health:")
                    visible: root.health > 0 && !root.isBroken
                }

                RightLabel {
                    text: i18ndc(root.domain, "Placeholder is battery health percentage", "%1%", root.health)
                    visible: root.health > 0 && !root.isBroken
                }
            }

            InhibitionHint {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                visible: root.battery.batterySaver
                iconSource: "battery-profile-powersave-symbolic"
                text: i18n("Battery saver is on.")
            }
        }
    }
}
