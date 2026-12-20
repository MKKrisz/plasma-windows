/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QAbstractListModel>
#include <QList>
#include <QTimer>
#include <qqmlregistration.h>

struct IMMDeviceEnumerator;
struct IAudioEndpointVolume;

/*
 * Active Windows playback (Output) or recording (Input) devices with their
 * volume, like plasma-pa's sink / source models. Polls Core Audio: volumes
 * every 300 ms, the device list every 2 s.
 */
class AudioDeviceModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(Flow flow READ flow WRITE setFlow NOTIFY flowChanged)
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Flow {
        Output,
        Input,
    };
    Q_ENUM(Flow)

    enum Roles {
        NameRole = Qt::UserRole + 1, // "Speakers (Realtek(R) Audio)"
        DescriptionRole, // "Speakers"
        VolumeRole, // 0..1
        PercentRole,
        MutedRole,
        IsDefaultRole,
    };
    Q_ENUM(Roles)

    explicit AudioDeviceModel(QObject *parent = nullptr);
    ~AudioDeviceModel() override;

    Flow flow() const;
    void setFlow(Flow flow);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE void setVolume(int row, qreal volume);
    Q_INVOKABLE void setMuted(int row, bool muted);
    Q_INVOKABLE void setDefault(int row);

Q_SIGNALS:
    void flowChanged();
    void countChanged();

private:
    struct Device {
        QString id;
        QString name;
        QString description;
        IAudioEndpointVolume *endpoint = nullptr;
        qreal volume = 0.0;
        bool muted = false;
        bool isDefault = false;
    };

    void tick();
    void reloadDevices();
    void readVolumes();
    void clear();

    QTimer m_timer;
    int m_ticks = 0;
    bool m_comInitialized = false;
    Flow m_flow = Output;
    IMMDeviceEnumerator *m_enumerator = nullptr;
    QList<Device> m_devices;
};
