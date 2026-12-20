/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QObject>
#include <QString>
#include <QTimer>
#include <qqmlregistration.h>

struct IMMDeviceEnumerator;
struct IAudioEndpointVolume;

/*
 * Volume of the default Windows playback device (Core Audio).
 *
 * Polls the default endpoint every 300 ms, so changes made with the
 * keyboard volume keys, the Windows flyout or a device switch (headphones
 * plugged in) show up without COM callbacks.
 */
class VolumeController : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool available READ available NOTIFY availableChanged)
    Q_PROPERTY(qreal volume READ volume WRITE setVolume NOTIFY volumeChanged)
    Q_PROPERTY(int percent READ percent NOTIFY volumeChanged)
    Q_PROPERTY(bool muted READ muted WRITE setMuted NOTIFY mutedChanged)
    Q_PROPERTY(QString deviceName READ deviceName NOTIFY deviceNameChanged)
    Q_PROPERTY(QString iconName READ iconName NOTIFY iconNameChanged)

public:
    explicit VolumeController(QObject *parent = nullptr);
    ~VolumeController() override;

    bool available() const;
    qreal volume() const;
    void setVolume(qreal volume);
    int percent() const;
    bool muted() const;
    void setMuted(bool muted);
    QString deviceName() const;
    QString iconName() const;

    Q_INVOKABLE void changeVolume(int deltaPercent);
    Q_INVOKABLE void toggleMuted();

Q_SIGNALS:
    void availableChanged();
    void volumeChanged();
    void mutedChanged();
    void deviceNameChanged();
    void iconNameChanged();

private:
    void refresh();
    void releaseEndpoint();
    void setAvailable(bool available);
    void setDeviceName(const QString &name);

    QTimer m_timer;
    bool m_comInitialized = false;
    IMMDeviceEnumerator *m_enumerator = nullptr;
    IAudioEndpointVolume *m_endpoint = nullptr;
    QString m_deviceId;
    QString m_deviceName;
    bool m_available = false;
    qreal m_volume = 0.0;
    bool m_muted = false;
};
