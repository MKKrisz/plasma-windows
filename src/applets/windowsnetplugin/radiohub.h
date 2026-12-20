/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QObject>
#include <QThread>
#include <QTimer>
#include <QVariantList>

/*
 * Wi-Fi / Bluetooth radio states and paired Bluetooth devices.
 *
 * The WinRT calls block, so RadioWorker runs them on its own thread every
 * few seconds. RadioHub is the GUI-thread side that the controllers share:
 * one worker for both tray items, created on first use.
 */

enum RadioState {
    RadioMissing = 0,
    RadioOn = 1,
    RadioOff = 2,
    RadioHardwareOff = 3,
};

class RadioWorker : public QObject
{
    Q_OBJECT

public:
    // Two workers on two threads: one for the radio switches, one for the
    // (sometimes slow) Bluetooth device enumeration, so a slow device query
    // never delays switching Wi-Fi or Bluetooth.
    enum Role { Radios, Devices };
    explicit RadioWorker(Role role)
        : m_role(role)
    {
    }

public Q_SLOTS:
    void start();
    void stop();
    void poll();
    void setRadio(int kind, bool on);
    void setWantDevices(bool want);

Q_SIGNALS:
    void radiosChanged(int wifi, int bluetooth);
    void devicesChanged(const QVariantList &devices);
    void radioSet(int kind, bool on, bool ok);

private:
    void pollRadios();
    void pollDevices();

    Role m_role;
    QTimer *m_timer = nullptr;
    int m_wifi = -1;
    int m_bluetooth = -1;
    bool m_wantDevices = false;
    QVariantList m_devices;
    bool m_devicesKnown = false;
};

class RadioHub : public QObject
{
    Q_OBJECT

public:
    static RadioHub *instance();
    ~RadioHub() override;

    int wifiState() const { return m_wifi; }
    int bluetoothState() const { return m_bluetooth; }
    QVariantList bluetoothDevices() const { return m_devices; }
    // True once the worker has answered at least once.
    bool ready() const { return m_ready; }

    // kind: 0 = Wi-Fi, 1 = Bluetooth
    void setRadio(int kind, bool on);
    void refresh();
    // Bluetooth device enumeration only runs while someone wants it.
    void addDeviceWatcher();
    void removeDeviceWatcher();

Q_SIGNALS:
    void radiosChanged();
    void devicesChanged();
    // After a switch request finished; ok = Windows accepted it.
    void radioSet(int kind, bool on, bool ok);

private:
    explicit RadioHub(QObject *parent);

    QThread m_thread;
    QThread m_deviceThread;
    RadioWorker *m_worker = nullptr;
    RadioWorker *m_deviceWorker = nullptr;
    int m_wifi = RadioMissing;
    int m_bluetooth = RadioMissing;
    QVariantList m_devices;
    bool m_ready = false;
    int m_deviceWatchers = 0;
};
