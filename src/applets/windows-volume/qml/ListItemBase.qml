/*
    SPDX-FileCopyrightText: 2014-2015 Harald Sitter <sitter@kde.org>
    SPDX-FileCopyrightText: 2019 Sefa Eyeoglu <contact@scrumplex.net>
    SPDX-FileCopyrightText: 2022 ivan (@ratijas) tkachenko <me@ratijas.tk>
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors

    SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
*/
// One device or application row, laid out like plasma-pa's ListItemBase.qml:
//   [radio/name ................ ⋮]
//   [mute] [======slider=====] 94%
// Data comes from AudioDeviceModel / AudioSessionModel instead of PulseAudio.

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PC3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PC3.ItemDelegate {
    id: item

    readonly property string domain: "plasma_applet_org.kde.plasma.volume"

    // "sink" | "source" | "sink-input" (same names as plasma-pa)
    required property string type
    required property var listModel
    required property int index
    required property string label
    property string fullNameToShowOnHover: ""
    property string iconSource: ""
    required property real volume
    required property int percent
    required property bool muted
    property bool isDefault: false

    readonly property bool isStream: type === "sink-input"
    readonly property bool isPlayback: type.startsWith("sink")
    // Radio buttons choose the default device when there is a choice.
    readonly property bool showDefaultButton: !isStream && ListView.view && ListView.view.count > 1

    background.visible: highlighted
    highlighted: activeFocus
    hoverEnabled: false
    Accessible.name: label
    Accessible.description: percentText.text

    function volumeIconName(): string {
        const prefix = isPlayback ? "audio-volume" : "microphone-sensitivity";
        if (muted || percent <= 0) {
            return prefix + "-muted";
        }
        if (percent <= 25) {
            return prefix + "-low";
        }
        if (percent <= 75) {
            return prefix + "-medium";
        }
        return prefix + "-high";
    }

    function setVolume(value: real): void {
        listModel.setVolume(index, value);
    }

    function toggleMute(): void {
        listModel.setMuted(index, !muted);
    }

    function setAsDefault(): void {
        if (!isStream) {
            listModel.setDefault(index);
        }
    }

    contentItem: RowLayout {
        spacing: item.spacing

        Kirigami.Icon {
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            implicitHeight: Kirigami.Units.iconSizes.medium
            implicitWidth: implicitHeight
            source: item.iconSource
            visible: item.isStream
        }

        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.minimumHeight: contextMenuButton.implicitHeight
                spacing: Kirigami.Units.smallSpacing

                PC3.RadioButton {
                    id: defaultButton
                    visible: item.showDefaultButton
                    Layout.fillWidth: true
                    Layout.leftMargin: Math.round((muteButton.width - indicator.width) / 2)
                    spacing: Kirigami.Units.smallSpacing + Math.round((muteButton.width - indicator.width) / 2)
                    text: item.label
                    checked: item.isDefault
                    activeFocusOnTab: false
                    Accessible.ignored: true
                    onToggled: {
                        if (checked) {
                            item.setAsDefault();
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    visible: !defaultButton.visible
                    implicitHeight: Math.max(friendlyLabel.implicitHeight, longLabel.implicitHeight)

                    PC3.Label {
                        id: friendlyLabel
                        anchors {
                            left: parent.left
                            verticalCenter: parent.verticalCenter
                        }
                        width: Math.min(implicitWidth, parent.width)
                        text: item.label
                        textFormat: Text.PlainText
                        elide: Text.ElideRight

                        HoverHandler {
                            id: labelHover
                            enabled: item.fullNameToShowOnHover !== ""
                        }
                    }

                    // Full device name, only on hover (as in plasma-pa).
                    PC3.Label {
                        id: longLabel
                        anchors {
                            left: friendlyLabel.right
                            leftMargin: Kirigami.Units.smallSpacing
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                        }
                        visible: width > 0 && opacity > 0
                        opacity: labelHover.hovered ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Kirigami.Units.shortDuration
                                easing.type: Easing.InOutQuad
                            }
                        }
                        text: "(" + item.fullNameToShowOnHover + ")"
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                    }
                }

                SmallToolButton {
                    id: contextMenuButton
                    icon.name: "view-more-symbolic"
                    checked: contextMenu.status !== PlasmaExtras.Menu.Closed
                    onPressed: {
                        contextMenu.visualParent = this;
                        contextMenu.openRelative();
                    }
                    text: i18ndc(item.domain, "@action:button", "Additional Options")
                    Accessible.role: Accessible.ButtonMenu
                    PC3.ToolTip {
                        text: i18nd(item.domain, "Show additional options for %1", item.label)
                        textFormat: Text.PlainText
                    }
                }
            }

            RowLayout {
                spacing: Kirigami.Units.smallSpacing

                SmallToolButton {
                    id: muteButton
                    Layout.leftMargin: defaultButton.visible ? defaultButton.indicator.width + defaultButton.spacing : 0
                    icon.name: item.volumeIconName()
                    checked: item.muted
                    onClicked: item.toggleMute()
                    text: item.muted ? i18ndc(item.domain, "@action:button", "Unmute") : i18ndc(item.domain, "@action:button", "Mute")
                    PC3.ToolTip {
                        text: item.muted ? i18nd(item.domain, "Unmute %1", item.label) : i18nd(item.domain, "Mute %1", item.label)
                        textFormat: Text.PlainText
                    }
                }

                PC3.Slider {
                    id: slider
                    Layout.fillWidth: true
                    from: 0
                    to: 100
                    stepSize: 1
                    value: item.percent
                    opacity: item.muted ? 0.5 : 1
                    // Keeps the groove from showing through the handle.
                    layer.enabled: opacity < 1
                    activeFocusOnTab: false
                    wheelEnabled: false
                    Accessible.name: i18ndc(item.domain, "Accessibility data on volume slider", "Adjust volume for %1", item.label)

                    onMoved: item.setVolume(value / 100)
                    onPressedChanged: {
                        if (!pressed) {
                            value = Qt.binding(() => item.percent);
                        }
                    }

                    // Same wheel handling as plasma-pa's VolumeSlider: 5% per notch.
                    WheelHandler {
                        orientation: Qt.Vertical | Qt.Horizontal
                        property int wheelDelta: 0
                        acceptedButtons: Qt.NoButton
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: wheel => {
                            const delta = (wheel.angleDelta.y || -wheel.angleDelta.x) * (wheel.inverted ? -1 : 1);
                            wheelDelta += delta;
                            let steps = 0;
                            while (wheelDelta >= 120) {
                                wheelDelta -= 120;
                                steps++;
                            }
                            while (wheelDelta <= -120) {
                                wheelDelta += 120;
                                steps--;
                            }
                            if (steps !== 0) {
                                item.setVolume(Math.max(0, Math.min(100, item.percent + steps * 5)) / 100);
                            }
                        }
                    }
                }

                PC3.Label {
                    id: percentText
                    Layout.alignment: Qt.AlignHCenter
                    Layout.minimumWidth: percentMetrics.advanceWidth
                    horizontalAlignment: Qt.AlignRight
                    text: i18ndc(item.domain, "volume percentage", "%1%", slider.pressed ? Math.round(slider.value) : item.percent)
                    textFormat: Text.PlainText
                }

                TextMetrics {
                    id: percentMetrics
                    font: percentText.font
                    text: i18ndc(item.domain, "only used for sizing, should be widest possible string", "100%")
                }
            }
        }
    }

    // Middle-click mutes, right-click opens the menu (as in plasma-pa).
    MouseArea {
        z: -1
        parent: item
        anchors.fill: parent
        acceptedButtons: Qt.MiddleButton | Qt.RightButton
        onPressed: mouse => {
            if (mouse.button === Qt.RightButton) {
                contextMenu.visualParent = this;
                contextMenu.open(mouse.x, mouse.y);
            }
        }
        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton) {
                item.toggleMute();
            }
        }
    }

    PlasmaExtras.Menu {
        id: contextMenu
        placement: PlasmaExtras.Menu.BottomPosedLeftAlignedPopup

        PlasmaExtras.MenuItem {
            visible: !item.isStream && !item.isDefault
            text: item.isPlayback ? i18nd(item.domain, "Play all audio via this device") : i18nd(item.domain, "Record all audio via this device")
            icon: "audio-card"
            onClicked: item.setAsDefault()
        }
        PlasmaExtras.MenuItem {
            text: item.muted ? i18ndc(item.domain, "@action:button", "Unmute") : i18ndc(item.domain, "@action:button", "Mute")
            icon: item.isPlayback ? "audio-volume-muted" : "microphone-sensitivity-muted"
            onClicked: item.toggleMute()
        }
    }

    Keys.onPressed: event => {
        const k = event.key;
        if (k === Qt.Key_M) {
            toggleMute();
        } else if (k >= Qt.Key_0 && k <= Qt.Key_9) {
            setVolume((k - Qt.Key_0) / 10);
        } else if (k === Qt.Key_Return) {
            setAsDefault();
        } else {
            return;
        }
        event.accepted = true;
    }
}
