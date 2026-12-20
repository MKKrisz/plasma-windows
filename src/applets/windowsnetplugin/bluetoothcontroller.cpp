/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "bluetoothcontroller.h"

#include "iconutil.h"
#include "radiohub.h"

#include <QVariantMap>

#include <algorithm>

namespace
{
struct TypeAndIcon {
    QString type;
    QStringList icons;
};

// Same device types and icons as BluezQt / bluedevil, from the Bluetooth
// class of device (classic) or the GATT appearance (LE).
TypeAndIcon classify(int codMajor, int codMinor, int leAppearance, const QString &name)
{
    auto make = [](const char *type, std::initializer_list<const char *> icons) {
        TypeAndIcon t;
        t.type = QString::fromLatin1(type);
        for (const char *icon : icons) {
            t.icons << QString::fromLatin1(icon);
        }
        return t;
    };

    if (codMajor >= 0) {
        switch (codMajor) {
        case 1: // computer
            return codMinor == 3 || codMinor == 4 ? make("computer", {"computer-laptop", "computer"}) : make("computer", {"computer"});
        case 2: // phone
            return make("phone", {"phone", "smartphone"});
        case 3:
            return make("network", {"network-wireless"});
        case 4: // audio / video
            switch (codMinor) {
            case 1:
            case 2:
                return make("headset", {"audio-headset", "audio-headphones"});
            case 6:
                return make("headphones", {"audio-headphones", "audio-headset"});
            case 5:
            case 7:
            case 10:
                return make("audiovideo", {"audio-speakers-symbolic", "audio-card"});
            case 13:
            case 14:
                return make("camera", {"camera-web", "camera-video"});
            default:
                return make("audiovideo", {"audio-card"});
            }
        case 5: { // peripheral
            const int low = codMinor & 0x0F;
            if (low == 1 || low == 2) {
                return make("joypad", {"input-gaming"});
            }
            if (low == 5) {
                return make("tablet", {"input-tablet"});
            }
            if (codMinor & 0x20) {
                return make("mouse", {"input-mouse"});
            }
            if (codMinor & 0x10) {
                return make("keyboard", {"input-keyboard"});
            }
            return make("peripheral", {"input-keyboard"});
        }
        case 6: // imaging
            if (codMinor & 0x20) {
                return make("printer", {"printer"});
            }
            if (codMinor & 0x08) {
                return make("camera", {"camera-photo"});
            }
            return make("imaging", {"scanner", "printer"});
        case 7:
            return make("wearable", {"preferences-system-bluetooth"});
        case 8:
            return make("toy", {"preferences-system-bluetooth"});
        case 9:
            return make("health", {"preferences-system-bluetooth"});
        default:
            break;
        }
    }

    if (leAppearance > 0) {
        const int category = leAppearance >> 6;
        const int sub = leAppearance & 0x3F;
        switch (category) {
        case 1:
            return make("phone", {"phone", "smartphone"});
        case 2:
            return make("computer", {"computer"});
        case 3:
            return make("wearable", {"preferences-system-bluetooth"});
        case 15: // HID
            switch (sub) {
            case 1:
                return make("keyboard", {"input-keyboard"});
            case 2:
                return make("mouse", {"input-mouse"});
            case 3:
            case 4:
                return make("joypad", {"input-gaming"});
            case 5:
                return make("tablet", {"input-tablet"});
            default:
                return make("peripheral", {"input-keyboard"});
            }
        case 37: // ear-worn (earbuds, headsets)
        case 33: // audio sink
            return make("headphones", {"audio-headphones", "audio-headset"});
        default:
            break;
        }
    }

    // LE devices often have no appearance; guess from the name.
    const QString lower = name.toLower();
    if (lower.contains(QLatin1String("mouse")) || lower.contains(QLatin1String("mx "))) {
        return make("mouse", {"input-mouse"});
    }
    if (lower.contains(QLatin1String("keyboard")) || lower.contains(QLatin1String("keys"))) {
        return make("keyboard", {"input-keyboard"});
    }
    if (lower.contains(QLatin1String("buds")) || lower.contains(QLatin1String("headphone")) || lower.contains(QLatin1String("airpods"))
        || lower.contains(QLatin1String("wh-")) || lower.contains(QLatin1String("wf-"))) {
        return make("headphones", {"audio-headphones"});
    }
    if (lower.contains(QLatin1String("controller")) || lower.contains(QLatin1String("gamepad"))) {
        return make("joypad", {"input-gaming"});
    }
    return make("other", {});
}
}

// ---- BluetoothDeviceModel ---------------------------------------------------

int BluetoothDeviceModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : static_cast<int>(m_devices.size());
}

QVariant BluetoothDeviceModel::data(const QModelIndex &index, int role) const
{
    if (!checkIndex(index, CheckIndexOption::IndexIsValid | CheckIndexOption::ParentIsInvalid)) {
        return {};
    }
    const Device &d = m_devices[static_cast<size_t>(index.row())];
    switch (role) {
    case IdRole:
        return d.id;
    case Qt::DisplayRole:
    case NameRole:
        return d.name;
    case AddressRole:
        return d.address;
    case ConnectedRole:
        return d.connected;
    case DeviceTypeRole:
        return d.type;
    case IconNameRole:
        return d.iconName;
    }
    return {};
}

QHash<int, QByteArray> BluetoothDeviceModel::roleNames() const
{
    return {
        {IdRole, "Id"},
        {NameRole, "Name"},
        {AddressRole, "Address"},
        {ConnectedRole, "Connected"},
        {DeviceTypeRole, "DeviceType"},
        {IconNameRole, "IconName"},
    };
}

void BluetoothDeviceModel::setDevices(std::vector<Device> devices)
{
    const bool sameRows = devices.size() == m_devices.size() && std::equal(devices.begin(), devices.end(), m_devices.begin(), [](const Device &a, const Device &b) {
                              return a.id == b.id;
                          });
    if (sameRows) {
        for (size_t i = 0; i < devices.size(); ++i) {
            if (!(devices[i] == m_devices[i])) {
                m_devices[i] = devices[i];
                const QModelIndex idx = index(static_cast<int>(i));
                Q_EMIT dataChanged(idx, idx);
            }
        }
        return;
    }
    const auto oldCount = m_devices.size();
    beginResetModel();
    m_devices = std::move(devices);
    endResetModel();
    if (oldCount != m_devices.size()) {
        Q_EMIT countChanged();
    }
}

// ---- BluetoothController ----------------------------------------------------

BluetoothController::BluetoothController(QObject *parent)
    : QObject(parent)
    , m_model(new BluetoothDeviceModel(this))
{
    auto *hub = RadioHub::instance();
    connect(hub, &RadioHub::radiosChanged, this, [this] {
        if (m_pending >= 0 && (RadioHub::instance()->bluetoothState() == RadioOn) == (m_pending == 1)) {
            m_pending = -1;
        }
        Q_EMIT stateChanged();
        Q_EMIT iconNameChanged();
    });
    connect(hub, &RadioHub::radioSet, this, [this](int kind, bool, bool ok) {
        if (kind == 1 && !ok) {
            m_pending = -1;
            Q_EMIT stateChanged();
            Q_EMIT iconNameChanged();
        }
    });
    connect(hub, &RadioHub::devicesChanged, this, &BluetoothController::updateDevices);
    hub->addDeviceWatcher();
    updateDevices();
}

BluetoothController::~BluetoothController()
{
    RadioHub::instance()->removeDeviceWatcher();
}

bool BluetoothController::available() const
{
    const int state = RadioHub::instance()->bluetoothState();
    return state != RadioMissing;
}

bool BluetoothController::enabled() const
{
    if (m_pending >= 0 && m_pendingClock.isValid() && m_pendingClock.elapsed() < 10000) {
        return m_pending == 1;
    }
    return RadioHub::instance()->bluetoothState() == RadioOn;
}

void BluetoothController::setEnabled(bool enabled)
{
    m_pending = enabled ? 1 : 0;
    m_pendingClock.start();
    RadioHub::instance()->setRadio(1, enabled);
    Q_EMIT stateChanged();
    Q_EMIT iconNameChanged();
}

bool BluetoothController::hardwareBlocked() const
{
    return RadioHub::instance()->bluetoothState() == RadioHardwareOff;
}

bool BluetoothController::ready() const
{
    return RadioHub::instance()->ready();
}

QString BluetoothController::iconName() const
{
    // bluedevil's tray icons.
    if (!available() || !enabled()) {
        return firstThemeIcon({QStringLiteral("network-bluetooth-inactive"), QStringLiteral("network-bluetooth")});
    }
    if (m_connectedCount > 0) {
        return firstThemeIcon({QStringLiteral("network-bluetooth-activated"), QStringLiteral("network-bluetooth")});
    }
    return firstThemeIcon({QStringLiteral("network-bluetooth"), QStringLiteral("preferences-system-bluetooth")});
}

void BluetoothController::refresh()
{
    RadioHub::instance()->refresh();
}

void BluetoothController::updateDevices()
{
    std::vector<BluetoothDeviceModel::Device> devices;
    const QStringList fallbackIcons = {QStringLiteral("preferences-system-bluetooth"), QStringLiteral("network-bluetooth")};
    for (const QVariant &v : RadioHub::instance()->bluetoothDevices()) {
        const QVariantMap map = v.toMap();
        BluetoothDeviceModel::Device d;
        d.id = map.value(QStringLiteral("id")).toString();
        d.name = map.value(QStringLiteral("name")).toString();
        d.address = map.value(QStringLiteral("address")).toString().toUpper();
        d.connected = map.value(QStringLiteral("connected")).toBool();
        const auto t = classify(map.value(QStringLiteral("codMajor")).toInt(),
                                map.value(QStringLiteral("codMinor")).toInt(),
                                map.value(QStringLiteral("leAppearance")).toInt(),
                                d.name);
        d.type = t.type;
        d.iconName = firstThemeIcon(t.icons + fallbackIcons);
        devices.push_back(d);
    }
    // bluedevil: connected devices first, then by name.
    std::sort(devices.begin(), devices.end(), [](const auto &a, const auto &b) {
        if (a.connected != b.connected) {
            return a.connected;
        }
        return a.name.localeAwareCompare(b.name) < 0;
    });

    int connected = 0;
    QStringList names;
    for (const auto &d : devices) {
        if (d.connected) {
            ++connected;
            names << d.name;
        }
    }
    m_model->setDevices(std::move(devices));
    const QString joined = names.join(QLatin1Char('\n'));
    if (connected != m_connectedCount || joined != m_connectedNames) {
        m_connectedCount = connected;
        m_connectedNames = joined;
        Q_EMIT devicesChanged();
        Q_EMIT iconNameChanged();
    }
}
