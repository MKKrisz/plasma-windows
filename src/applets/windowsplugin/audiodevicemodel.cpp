/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "audiodevicemodel.h"

#include "audioutil.h"

#include <QStringList>

#include <utility>

AudioDeviceModel::AudioDeviceModel(QObject *parent)
    : QAbstractListModel(parent)
{
    m_comInitialized = SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED));
    CoCreateInstance(__uuidof(MMDeviceEnumerator),
                     nullptr,
                     CLSCTX_ALL,
                     __uuidof(IMMDeviceEnumerator),
                     reinterpret_cast<void **>(&m_enumerator));

    connect(&m_timer, &QTimer::timeout, this, &AudioDeviceModel::tick);
    m_timer.start(300);
    reloadDevices();
}

AudioDeviceModel::~AudioDeviceModel()
{
    m_timer.stop();
    clear();
    AudioUtil::release(m_enumerator);
    if (m_comInitialized) {
        CoUninitialize();
    }
}

void AudioDeviceModel::clear()
{
    for (Device &d : m_devices) {
        AudioUtil::release(d.endpoint);
    }
    m_devices.clear();
}

AudioDeviceModel::Flow AudioDeviceModel::flow() const
{
    return m_flow;
}

void AudioDeviceModel::setFlow(Flow flow)
{
    if (m_flow == flow) {
        return;
    }
    m_flow = flow;
    Q_EMIT flowChanged();
    reloadDevices();
}

void AudioDeviceModel::tick()
{
    // Device list every ~2 s, volumes every tick.
    if (++m_ticks % 7 == 0) {
        reloadDevices();
    } else {
        readVolumes();
    }
}

void AudioDeviceModel::reloadDevices()
{
    if (!m_enumerator) {
        return;
    }
    const EDataFlow dataFlow = m_flow == Output ? eRender : eCapture;

    IMMDeviceCollection *collection = nullptr;
    if (FAILED(m_enumerator->EnumAudioEndpoints(dataFlow, DEVICE_STATE_ACTIVE, &collection)) || !collection) {
        return;
    }
    UINT count = 0;
    collection->GetCount(&count);

    QStringList ids;
    QList<IMMDevice *> found;
    for (UINT i = 0; i < count; ++i) {
        IMMDevice *device = nullptr;
        if (SUCCEEDED(collection->Item(i, &device)) && device) {
            ids << AudioUtil::deviceId(device);
            found << device;
        }
    }
    collection->Release();

    QStringList currentIds;
    for (const Device &d : std::as_const(m_devices)) {
        currentIds << d.id;
    }

    if (ids != currentIds) {
        const int oldCount = m_devices.size();
        beginResetModel();
        clear();
        for (int i = 0; i < found.size(); ++i) {
            Device d;
            d.id = ids.at(i);
            d.name = AudioUtil::stringProperty(found.at(i), AudioUtil::kFriendlyName);
            d.description = AudioUtil::stringProperty(found.at(i), AudioUtil::kDeviceDesc);
            if (d.description.isEmpty()) {
                d.description = d.name;
            }
            if (FAILED(found.at(i)->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, reinterpret_cast<void **>(&d.endpoint)))) {
                d.endpoint = nullptr;
            }
            m_devices << d;
        }
        endResetModel();
        if (oldCount != m_devices.size()) {
            Q_EMIT countChanged();
        }
    }
    for (IMMDevice *device : std::as_const(found)) {
        device->Release();
    }

    // Default device marker.
    const QString defaultId = AudioUtil::defaultDeviceId(m_enumerator, dataFlow);
    for (int i = 0; i < m_devices.size(); ++i) {
        const bool isDefault = m_devices.at(i).id == defaultId;
        if (m_devices.at(i).isDefault != isDefault) {
            m_devices[i].isDefault = isDefault;
            Q_EMIT dataChanged(index(i), index(i), {IsDefaultRole});
        }
    }

    readVolumes();
}

void AudioDeviceModel::readVolumes()
{
    for (int i = 0; i < m_devices.size(); ++i) {
        Device &d = m_devices[i];
        if (!d.endpoint) {
            continue;
        }
        QList<int> roles;
        float level = 0.0f;
        if (SUCCEEDED(d.endpoint->GetMasterVolumeLevelScalar(&level))) {
            const qreal v = qBound<qreal>(0.0, level, 1.0);
            if (qAbs(v - d.volume) > 0.001) {
                d.volume = v;
                roles << VolumeRole << PercentRole;
            }
        }
        BOOL mute = FALSE;
        if (SUCCEEDED(d.endpoint->GetMute(&mute)) && (mute != FALSE) != d.muted) {
            d.muted = mute != FALSE;
            roles << MutedRole;
        }
        if (!roles.isEmpty()) {
            Q_EMIT dataChanged(index(i), index(i), roles);
        }
    }
}

int AudioDeviceModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_devices.size();
}

QVariant AudioDeviceModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_devices.size()) {
        return {};
    }
    const Device &d = m_devices.at(index.row());
    switch (role) {
    case Qt::DisplayRole:
    case NameRole:
        return d.name;
    case DescriptionRole:
        return d.description;
    case VolumeRole:
        return d.volume;
    case PercentRole:
        return qRound(d.volume * 100.0);
    case MutedRole:
        return d.muted;
    case IsDefaultRole:
        return d.isDefault;
    }
    return {};
}

QHash<int, QByteArray> AudioDeviceModel::roleNames() const
{
    return {
        {NameRole, "Name"},
        {DescriptionRole, "Description"},
        {VolumeRole, "Volume"},
        {PercentRole, "Percent"},
        {MutedRole, "Muted"},
        {IsDefaultRole, "IsDefault"},
    };
}

void AudioDeviceModel::setVolume(int row, qreal volume)
{
    if (row < 0 || row >= m_devices.size() || !m_devices.at(row).endpoint) {
        return;
    }
    Device &d = m_devices[row];
    volume = qBound<qreal>(0.0, volume, 1.0);
    d.endpoint->SetMasterVolumeLevelScalar(static_cast<float>(volume), nullptr);
    d.volume = volume;
    QList<int> roles{VolumeRole, PercentRole};
    // Like the Windows flyout: moving the slider up unmutes.
    if (d.muted && volume > 0.0) {
        d.endpoint->SetMute(FALSE, nullptr);
        d.muted = false;
        roles << MutedRole;
    }
    Q_EMIT dataChanged(index(row), index(row), roles);
}

void AudioDeviceModel::setMuted(int row, bool muted)
{
    if (row < 0 || row >= m_devices.size() || !m_devices.at(row).endpoint) {
        return;
    }
    Device &d = m_devices[row];
    d.endpoint->SetMute(muted ? TRUE : FALSE, nullptr);
    d.muted = muted;
    Q_EMIT dataChanged(index(row), index(row), {MutedRole});
}

void AudioDeviceModel::setDefault(int row)
{
    if (row < 0 || row >= m_devices.size()) {
        return;
    }
    AudioUtil::setDefaultDevice(m_devices.at(row).id);
    reloadDevices();
}

#include "moc_audiodevicemodel.cpp"
