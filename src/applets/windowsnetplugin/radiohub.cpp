/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "radiohub.h"

#include "winrtradio.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QElapsedTimer>
#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QStringList>
#include <QVariantMap>

#include <utility>

namespace
{
int toInt(WinRtRadio::State state)
{
    switch (state) {
    case WinRtRadio::State::On:
        return RadioOn;
    case WinRtRadio::State::Off:
        return RadioOff;
    case WinRtRadio::State::HardwareOff:
        return RadioHardwareOff;
    case WinRtRadio::State::Missing:
        break;
    }
    return RadioMissing;
}

// Small debug log: %LOCALAPPDATA%\plasma-win-session\radios.log
void debugLog(const QString &line)
{
    const QString dir = QDir::fromNativeSeparators(qEnvironmentVariable("LOCALAPPDATA")) + QStringLiteral("/plasma-win-session");
    QDir().mkpath(dir);
    QFile file(dir + QStringLiteral("/radios.log"));
    if (file.size() > 512 * 1024) {
        file.remove();
    }
    if (file.open(QIODevice::Append | QIODevice::Text)) {
        file.write((QDateTime::currentDateTime().toString(Qt::ISODateWithMs) + QLatin1Char(' ') + line + QLatin1Char('\n')).toUtf8());
    }
}

int wifiState()
{
    // Native Wifi first (synchronous, always current); the Radios API only
    // when there is no WLAN service.
    const auto wlan = WinRtRadio::wlanRadioState();
    if (wlan != WinRtRadio::State::Missing) {
        return toInt(wlan);
    }
    return toInt(WinRtRadio::radioState(WinRtRadio::Kind::WiFi));
}
}

// ---- RadioWorker (worker thread) ---------------------------------------

void RadioWorker::start()
{
    WinRtRadio::initThread();
    m_timer = new QTimer(this);
    connect(m_timer, &QTimer::timeout, this, &RadioWorker::poll);
    m_timer->start(2000);
    poll();
}

void RadioWorker::stop()
{
    delete m_timer;
    m_timer = nullptr;
    WinRtRadio::uninitThread();
}

void RadioWorker::poll()
{
    if (m_role == Radios) {
        pollRadios();
    } else {
        pollDevices();
    }
}

void RadioWorker::pollRadios()
{
    const int wifi = wifiState();
    const int bluetooth = toInt(WinRtRadio::radioState(WinRtRadio::Kind::Bluetooth));
    if (wifi != m_wifi || bluetooth != m_bluetooth) {
        debugLog(QStringLiteral("radios: wifi=%1 bluetooth=%2 (0 missing, 1 on, 2 off, 3 hw off)").arg(wifi).arg(bluetooth));
        m_wifi = wifi;
        m_bluetooth = bluetooth;
        Q_EMIT radiosChanged(wifi, bluetooth);
    }
}

void RadioWorker::pollDevices()
{
    if (!m_wantDevices) {
        return;
    }
    QElapsedTimer clock;
    clock.start();
    const int bluetooth = toInt(WinRtRadio::radioState(WinRtRadio::Kind::Bluetooth));
    if (bluetooth != RadioOn) {
        WinRtRadio::clearDeviceCache();
    }
    QVariantList devices;
    if (bluetooth != RadioMissing) {
        for (const auto &dev : WinRtRadio::pairedBluetoothDevices()) {
            QVariantMap map;
            map[QStringLiteral("id")] = QString::fromStdWString(dev.id);
            map[QStringLiteral("name")] = QString::fromStdWString(dev.name);
            map[QStringLiteral("address")] = QString::fromStdWString(dev.address);
            // A switched-off radio still remembers "connected" for a moment.
            map[QStringLiteral("connected")] = dev.connected && bluetooth == RadioOn;
            map[QStringLiteral("lowEnergy")] = dev.lowEnergy;
            map[QStringLiteral("codMajor")] = dev.codMajor;
            map[QStringLiteral("codMinor")] = dev.codMinor;
            map[QStringLiteral("leAppearance")] = dev.leAppearance;
            devices.append(map);
        }
    }
    if (clock.elapsed() > 2000) {
        debugLog(QStringLiteral("bluetooth device query took %1 ms").arg(clock.elapsed()));
    }
    if (!m_devicesKnown || devices != m_devices) {
        QStringList summary;
        for (const auto &d : std::as_const(devices)) {
            const auto map = d.toMap();
            summary << map.value(QStringLiteral("name")).toString() + (map.value(QStringLiteral("connected")).toBool() ? QStringLiteral(" [connected]") : QString());
        }
        debugLog(QStringLiteral("bluetooth devices: ") + summary.join(QStringLiteral(", ")));
        m_devicesKnown = true;
        m_devices = devices;
        Q_EMIT devicesChanged(devices);
    }
}

void RadioWorker::setRadio(int kind, bool on)
{
    std::wstring log;
    const bool ok = WinRtRadio::setRadioState(kind == 0 ? WinRtRadio::Kind::WiFi : WinRtRadio::Kind::Bluetooth, on, &log);
    debugLog(QStringLiteral("set %1 %2: %3 (%4)")
                 .arg(kind == 0 ? QStringLiteral("wifi") : QStringLiteral("bluetooth"), on ? QStringLiteral("on") : QStringLiteral("off"),
                      ok ? QStringLiteral("ok") : QStringLiteral("FAILED"), QString::fromStdWString(log)));
    Q_EMIT radioSet(kind, on, ok);
    poll();
}

void RadioWorker::setWantDevices(bool want)
{
    m_wantDevices = want;
    if (want) {
        m_devicesKnown = false;
        poll();
    }
}

// ---- RadioHub (GUI thread) ---------------------------------------------

RadioHub *RadioHub::instance()
{
    static RadioHub *hub = new RadioHub(QCoreApplication::instance());
    return hub;
}

RadioHub::RadioHub(QObject *parent)
    : QObject(parent)
{
    m_thread.setObjectName(QStringLiteral("plasma-windows-radios"));
    m_worker = new RadioWorker(RadioWorker::Radios);
    m_worker->moveToThread(&m_thread);
    connect(&m_thread, &QThread::finished, m_worker, &QObject::deleteLater);
    m_deviceThread.setObjectName(QStringLiteral("plasma-windows-bt-devices"));
    m_deviceWorker = new RadioWorker(RadioWorker::Devices);
    m_deviceWorker->moveToThread(&m_deviceThread);
    connect(&m_deviceThread, &QThread::finished, m_deviceWorker, &QObject::deleteLater);
    connect(m_worker, &RadioWorker::radiosChanged, this, [this](int wifi, int bluetooth) {
        m_wifi = wifi;
        m_bluetooth = bluetooth;
        m_ready = true;
        Q_EMIT radiosChanged();
        // Device connection states follow the Bluetooth radio.
        QMetaObject::invokeMethod(m_deviceWorker, &RadioWorker::poll, Qt::QueuedConnection);
    });
    connect(m_deviceWorker, &RadioWorker::devicesChanged, this, [this](const QVariantList &devices) {
        m_devices = devices;
        Q_EMIT devicesChanged();
    });
    connect(m_worker, &RadioWorker::radioSet, this, &RadioHub::radioSet);
    m_thread.start();
    m_deviceThread.start();
    QMetaObject::invokeMethod(m_worker, &RadioWorker::start, Qt::QueuedConnection);
    QMetaObject::invokeMethod(m_deviceWorker, &RadioWorker::start, Qt::QueuedConnection);
}

RadioHub::~RadioHub()
{
    QMetaObject::invokeMethod(m_worker, &RadioWorker::stop, Qt::BlockingQueuedConnection);
    m_thread.quit();
    m_thread.wait(5000);
    QMetaObject::invokeMethod(m_deviceWorker, &RadioWorker::stop, Qt::BlockingQueuedConnection);
    m_deviceThread.quit();
    m_deviceThread.wait(5000);
}

void RadioHub::setRadio(int kind, bool on)
{
    QMetaObject::invokeMethod(m_worker, [w = m_worker, kind, on] {
        w->setRadio(kind, on);
    }, Qt::QueuedConnection);
}

void RadioHub::refresh()
{
    QMetaObject::invokeMethod(m_worker, &RadioWorker::poll, Qt::QueuedConnection);
    QMetaObject::invokeMethod(m_deviceWorker, &RadioWorker::poll, Qt::QueuedConnection);
}

void RadioHub::addDeviceWatcher()
{
    if (m_deviceWatchers++ == 0) {
        QMetaObject::invokeMethod(m_deviceWorker, [w = m_deviceWorker] {
            w->setWantDevices(true);
        }, Qt::QueuedConnection);
    }
}

void RadioHub::removeDeviceWatcher()
{
    if (m_deviceWatchers > 0 && --m_deviceWatchers == 0) {
        QMetaObject::invokeMethod(m_deviceWorker, [w = m_deviceWorker] {
            w->setWantDevices(false);
        }, Qt::QueuedConnection);
    }
}
