/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QAbstractListModel>
#include <QElapsedTimer>
#include <QObject>
#include <qqmlregistration.h>

#include <vector>

/*
 * Paired Bluetooth devices (classic and LE), connected ones first.
 * DeviceType is a key like bluedevil's device types ("headset", "mouse",
 * ...); the applet turns it into a translated label.
 */
class BluetoothDeviceModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("Owned by BluetoothController")
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Roles {
        IdRole = Qt::UserRole + 1,
        NameRole,
        AddressRole,
        ConnectedRole,
        DeviceTypeRole,
        IconNameRole,
    };
    Q_ENUM(Roles)

    struct Device {
        QString id;
        QString name;
        QString address;
        bool connected = false;
        QString type;
        QString iconName;

        bool operator==(const Device &o) const
        {
            return id == o.id && name == o.name && address == o.address && connected == o.connected && type == o.type && iconName == o.iconName;
        }
    };

    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void setDevices(std::vector<Device> devices);

Q_SIGNALS:
    void countChanged();

private:
    std::vector<Device> m_devices;
};

/*
 * Bluetooth radio switch and paired devices for the tray. Connecting and
 * pairing happen in Windows' own Bluetooth flyout / Settings page, since
 * Windows has no public API to connect an arbitrary paired device.
 */
class BluetoothController : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool available READ available NOTIFY stateChanged)
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY stateChanged)
    Q_PROPERTY(bool hardwareBlocked READ hardwareBlocked NOTIFY stateChanged)
    Q_PROPERTY(bool ready READ ready NOTIFY stateChanged)
    Q_PROPERTY(int connectedCount READ connectedCount NOTIFY devicesChanged)
    Q_PROPERTY(QString connectedNames READ connectedNames NOTIFY devicesChanged)
    Q_PROPERTY(QString iconName READ iconName NOTIFY iconNameChanged)
    Q_PROPERTY(BluetoothDeviceModel *devices READ devices CONSTANT)

public:
    explicit BluetoothController(QObject *parent = nullptr);
    ~BluetoothController() override;

    bool available() const;
    bool enabled() const;
    void setEnabled(bool enabled);
    bool hardwareBlocked() const;
    bool ready() const;
    int connectedCount() const { return m_connectedCount; }
    QString connectedNames() const { return m_connectedNames; }
    QString iconName() const;
    BluetoothDeviceModel *devices() const { return m_model; }

    Q_INVOKABLE void refresh();

Q_SIGNALS:
    void stateChanged();
    void devicesChanged();
    void iconNameChanged();

private:
    void updateDevices();

    BluetoothDeviceModel *m_model = nullptr;
    int m_pending = -1; // requested on/off while Windows is switching
    QElapsedTimer m_pendingClock;
    int m_connectedCount = 0;
    QString m_connectedNames;
};
