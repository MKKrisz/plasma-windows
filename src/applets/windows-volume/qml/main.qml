/*
    SPDX-FileCopyrightText: 2014-2015 Harald Sitter <sitter@kde.org>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
*/
// Windows version of plasma-pa's volume applet. Same layout (Devices /
// Applications tabs, device rows with radio button + slider), but the data
// comes from Core Audio (org.kde.plasma.private.windows). Strings use
// plasma-pa's translation domain so its catalog translates them when it is
// installed.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PC3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

import org.kde.plasma.private.windows

PlasmoidItem {
    id: main

    readonly property string domain: "plasma_applet_org.kde.plasma.volume"
    readonly property string displayName: i18nd(domain, "Audio Volume")

    readonly property bool inPanel: [
        PlasmaCore.Types.TopEdge,
        PlasmaCore.Types.RightEdge,
        PlasmaCore.Types.BottomEdge,
        PlasmaCore.Types.LeftEdge,
    ].includes(Plasmoid.location)
    readonly property bool compactInPanel: inPanel && !!compactRepresentationItem?.visible

    // Default output device: tray icon, wheel, middle-click.
    VolumeController {
        id: defaultOutput
    }

    AudioDeviceModel {
        id: outputDevices
        flow: AudioDeviceModel.Output
    }

    AudioDeviceModel {
        id: inputDevices
        flow: AudioDeviceModel.Input
    }

    AudioSessionModel {
        id: streams
    }

    // Remembered while plasmashell runs (no config schema in this applet).
    property int currentTab: 0

    switchHeight: Kirigami.Units.gridUnit * 8
    switchWidth: Kirigami.Units.gridUnit * 14

    Plasmoid.title: displayName
    Plasmoid.icon: defaultOutput.iconName
    Plasmoid.status: PlasmaCore.Types.ActiveStatus

    toolTipMainText: {
        if (!defaultOutput.available) {
            return displayName;
        }
        if (defaultOutput.muted) {
            return i18nd(domain, "Audio Muted");
        }
        return i18nd(domain, "Volume at %1%", defaultOutput.percent);
    }
    toolTipSubText: {
        const lines = [];
        if (defaultOutput.available && outputDevices.count > 1) {
            lines.push(defaultOutput.deviceName);
        }
        if (defaultOutput.available) {
            lines.push(defaultOutput.muted ? i18nd(domain, "Middle-click to unmute") : i18nd(domain, "Middle-click to mute all audio"));
            lines.push(i18nd(domain, "Scroll to adjust volume"));
        } else {
            lines.push(i18nd(domain, "No output device"));
        }
        return lines.join("\n");
    }

    compactRepresentation: MouseArea {
        property int wheelDelta: 0
        property bool wasExpanded: false

        Layout.minimumWidth: height
        Layout.minimumHeight: width

        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onPressed: mouse => {
            if (mouse.button === Qt.LeftButton) {
                wasExpanded = main.expanded;
            } else if (mouse.button === Qt.MiddleButton) {
                defaultOutput.toggleMuted();
            }
        }
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                main.expanded = !wasExpanded;
            }
        }
        onWheel: wheel => {
            const delta = (wheel.inverted ? -1 : 1) * (wheel.angleDelta.y ? wheel.angleDelta.y : -wheel.angleDelta.x);
            if ((wheelDelta > 0 && delta < 0) || (wheelDelta < 0 && delta > 0)) {
                wheelDelta = 0;
            }
            wheelDelta += delta;
            while (wheelDelta >= 120) {
                wheelDelta -= 120;
                defaultOutput.changeVolume((wheel.modifiers & Qt.ShiftModifier) ? 1 : 5);
            }
            while (wheelDelta <= -120) {
                wheelDelta += 120;
                defaultOutput.changeVolume((wheel.modifiers & Qt.ShiftModifier) ? -1 : -5);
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

        Layout.minimumHeight: (main.inPanel && !main.compactInPanel) ? -1 : main.switchHeight
        Layout.minimumWidth: (main.inPanel && !main.compactInPanel) ? -1 : main.switchWidth
        Layout.preferredWidth: Kirigami.Units.gridUnit * 24
        Layout.preferredHeight: Kirigami.Units.gridUnit * 21

        collapseMarginsHint: true

        KeyNavigation.down: tabBar.currentItem

        header: PlasmaExtras.PlasmoidHeading {
            // Allow the tab bar to touch the header's bottom border
            bottomPadding: -bottomInset

            PC3.TabBar {
                id: tabBar
                anchors.fill: parent

                currentIndex: main.currentTab
                onCurrentIndexChanged: main.currentTab = currentIndex

                PC3.TabButton {
                    text: i18nd(main.domain, "Devices")
                }

                PC3.TabButton {
                    text: i18nd(main.domain, "Applications")
                }
            }
        }

        contentItem: StackLayout {
            currentIndex: tabBar.currentIndex

            // ---- Devices ------------------------------------------------
            PC3.ScrollView {
                id: devicesView
                PC3.ScrollBar.horizontal.policy: PC3.ScrollBar.AlwaysOff

                contentItem: Flickable {
                    contentHeight: devicesLayout.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: devicesLayout
                        width: parent.width
                        spacing: 0

                        PlasmaExtras.ListSectionHeader {
                            Layout.fillWidth: true
                            visible: outputList.count > 1 || inputList.count > 1
                            topPadding: Kirigami.Units.mediumSpacing
                            leftPadding: 2 * Kirigami.Units.smallSpacing
                            text: i18ndc(main.domain, "@title:group listview section header", "Output Devices")
                        }

                        ListView {
                            id: outputList
                            Layout.fillWidth: true
                            implicitHeight: contentHeight
                            interactive: false
                            visible: count > 0
                            model: outputDevices
                            currentIndex: -1
                            delegate: ListItemBase {
                                required property var model
                                width: ListView.view.width
                                type: "sink"
                                listModel: outputDevices
                                // Like plasma-pa: one device -> short name, full name on hover.
                                label: ListView.view.count > 1 ? model.Name : model.Description
                                fullNameToShowOnHover: ListView.view.count === 1 && model.Name !== model.Description ? model.Name : ""
                                volume: model.Volume
                                percent: model.Percent
                                muted: model.Muted
                                isDefault: model.IsDefault
                            }
                        }

                        Kirigami.Separator {
                            Layout.fillWidth: true
                            Layout.leftMargin: Kirigami.Units.smallSpacing * 2
                            Layout.rightMargin: Layout.leftMargin
                            Layout.topMargin: Kirigami.Units.smallSpacing
                            visible: outputList.count === 1 && inputList.count === 1
                        }

                        PlasmaExtras.ListSectionHeader {
                            Layout.fillWidth: true
                            visible: inputList.count > 0 && (outputList.count > 1 || inputList.count > 1)
                            topPadding: Kirigami.Units.smallSpacing
                            leftPadding: 2 * Kirigami.Units.smallSpacing
                            text: i18ndc(main.domain, "@title:group listview section header", "Input Devices")
                        }

                        ListView {
                            id: inputList
                            Layout.fillWidth: true
                            implicitHeight: contentHeight
                            interactive: false
                            visible: count > 0
                            model: inputDevices
                            currentIndex: -1
                            delegate: ListItemBase {
                                required property var model
                                width: ListView.view.width
                                type: "source"
                                listModel: inputDevices
                                label: ListView.view.count > 1 ? model.Name : model.Description
                                fullNameToShowOnHover: ListView.view.count === 1 && model.Name !== model.Description ? model.Name : ""
                                volume: model.Volume
                                percent: model.Percent
                                muted: model.Muted
                                isDefault: model.IsDefault
                            }
                        }
                    }
                }

                Loader {
                    parent: devicesView
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    active: outputList.count === 0 && inputList.count === 0
                    visible: active
                    sourceComponent: PlasmaExtras.PlaceholderMessage {
                        iconName: "audio-volume-muted"
                        text: i18nd(main.domain, "No output or input devices found")
                    }
                }
            }

            // ---- Applications -------------------------------------------
            PC3.ScrollView {
                id: streamsView
                PC3.ScrollBar.horizontal.policy: PC3.ScrollBar.AlwaysOff

                contentItem: Flickable {
                    contentHeight: streamsLayout.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: streamsLayout
                        width: parent.width
                        spacing: 0

                        ListView {
                            id: streamList
                            Layout.fillWidth: true
                            implicitHeight: contentHeight
                            interactive: false
                            visible: count > 0
                            model: streams
                            currentIndex: -1
                            delegate: ListItemBase {
                                required property var model
                                width: ListView.view.width
                                type: "sink-input"
                                listModel: streams
                                label: model.IsSystemSounds ? i18nd(main.domain, "Notification Sounds") : model.Name
                                iconSource: model.IconSource
                                volume: model.Volume
                                percent: model.Percent
                                muted: model.Muted
                            }
                        }
                    }
                }

                Loader {
                    parent: streamsView
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    active: streamList.count === 0
                    visible: active
                    sourceComponent: PlasmaExtras.PlaceholderMessage {
                        iconName: "edit-none"
                        text: i18nd(main.domain, "No applications playing or recording audio")
                    }
                }
            }
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18nd(main.domain, "Force mute all playback devices")
            icon.name: "audio-volume-muted"
            checkable: true
            checked: defaultOutput.muted
            onTriggered: defaultOutput.toggleMuted()
        },
        PlasmaCore.Action {
            text: i18n("Open Volume Mixer")
            icon.name: "view-media-equalizer"
            onTriggered: Qt.openUrlExternally("ms-settings:apps-volume")
        }
    ]

    PlasmaCore.Action {
        id: configureAction
        text: i18nd(main.domain, "&Configure Audio Devices…")
        icon.name: "configure"
        onTriggered: Qt.openUrlExternally("ms-settings:sound")
    }

    Component.onCompleted: {
        Plasmoid.setInternalAction("configure", configureAction);
    }
}
