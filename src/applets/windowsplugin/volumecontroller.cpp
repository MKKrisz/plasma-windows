/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "volumecontroller.h"

#include <QtMath>

#include <windows.h>

#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <propidl.h>

namespace
{
// PKEY_Device_FriendlyName ({a45c254e-df1c-4efd-8020-67d146a850e0}, 14).
// Defined here so the translation unit needs no <initguid.h> games.
const PROPERTYKEY kDeviceFriendlyName = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};

QString friendlyName(IMMDevice *device)
{
    QString name;
    IPropertyStore *store = nullptr;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store)) && store) {
        PROPVARIANT value;
        PropVariantInit(&value);
        if (SUCCEEDED(store->GetValue(kDeviceFriendlyName, &value)) && value.vt == VT_LPWSTR && value.pwszVal) {
            name = QString::fromWCharArray(value.pwszVal);
        }
        PropVariantClear(&value);
        store->Release();
    }
    return name;
}
}

VolumeController::VolumeController(QObject *parent)
    : QObject(parent)
{
    // Qt already initialised COM (STA) on the GUI thread: this returns
    // S_FALSE and only bumps the reference count, which we undo later.
    const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    m_comInitialized = SUCCEEDED(hr);

    CoCreateInstance(__uuidof(MMDeviceEnumerator),
                     nullptr,
                     CLSCTX_ALL,
                     __uuidof(IMMDeviceEnumerator),
                     reinterpret_cast<void **>(&m_enumerator));

    connect(&m_timer, &QTimer::timeout, this, &VolumeController::refresh);
    m_timer.start(300);
    refresh();
}

VolumeController::~VolumeController()
{
    m_timer.stop();
    releaseEndpoint();
    if (m_enumerator) {
        m_enumerator->Release();
        m_enumerator = nullptr;
    }
    if (m_comInitialized) {
        CoUninitialize();
    }
}

void VolumeController::releaseEndpoint()
{
    if (m_endpoint) {
        m_endpoint->Release();
        m_endpoint = nullptr;
    }
}

void VolumeController::refresh()
{
    if (!m_enumerator) {
        setAvailable(false);
        return;
    }

    IMMDevice *device = nullptr;
    if (FAILED(m_enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device)) || !device) {
        // No playback device at all (everything unplugged / disabled).
        releaseEndpoint();
        m_deviceId.clear();
        setDeviceName(QString());
        setAvailable(false);
        return;
    }

    QString id;
    LPWSTR rawId = nullptr;
    if (SUCCEEDED(device->GetId(&rawId)) && rawId) {
        id = QString::fromWCharArray(rawId);
        CoTaskMemFree(rawId);
    }

    if (!m_endpoint || id != m_deviceId) {
        // Default device changed (or first run): re-bind to the new one.
        releaseEndpoint();
        m_deviceId = id;
        if (FAILED(device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, reinterpret_cast<void **>(&m_endpoint)))) {
            m_endpoint = nullptr;
        }
        setDeviceName(friendlyName(device));
    }
    device->Release();

    if (!m_endpoint) {
        setAvailable(false);
        return;
    }

    float level = 0.0f;
    BOOL mute = FALSE;
    bool volumeDiffers = false;
    bool muteDiffers = false;
    if (SUCCEEDED(m_endpoint->GetMasterVolumeLevelScalar(&level))) {
        const qreal v = qBound<qreal>(0.0, level, 1.0);
        if (qAbs(v - m_volume) > 0.001) {
            m_volume = v;
            volumeDiffers = true;
        }
    }
    if (SUCCEEDED(m_endpoint->GetMute(&mute))) {
        const bool m = mute != FALSE;
        if (m != m_muted) {
            m_muted = m;
            muteDiffers = true;
        }
    }

    setAvailable(true);
    if (volumeDiffers) {
        Q_EMIT volumeChanged();
    }
    if (muteDiffers) {
        Q_EMIT mutedChanged();
    }
    if (volumeDiffers || muteDiffers) {
        Q_EMIT iconNameChanged();
    }
}

bool VolumeController::available() const
{
    return m_available;
}

void VolumeController::setAvailable(bool available)
{
    if (m_available == available) {
        return;
    }
    m_available = available;
    Q_EMIT availableChanged();
    Q_EMIT iconNameChanged();
}

qreal VolumeController::volume() const
{
    return m_volume;
}

int VolumeController::percent() const
{
    return qRound(m_volume * 100.0);
}

void VolumeController::setVolume(qreal volume)
{
    volume = qBound<qreal>(0.0, volume, 1.0);
    if (m_endpoint) {
        m_endpoint->SetMasterVolumeLevelScalar(static_cast<float>(volume), nullptr);
    }
    if (qAbs(volume - m_volume) > 0.001) {
        m_volume = volume;
        Q_EMIT volumeChanged();
        Q_EMIT iconNameChanged();
    }
    // Like the Windows flyout: turning the volume up unmutes.
    if (m_muted && volume > 0.0) {
        setMuted(false);
    }
}

void VolumeController::changeVolume(int deltaPercent)
{
    setVolume((percent() + deltaPercent) / 100.0);
}

bool VolumeController::muted() const
{
    return m_muted;
}

void VolumeController::setMuted(bool muted)
{
    if (m_endpoint) {
        m_endpoint->SetMute(muted ? TRUE : FALSE, nullptr);
    }
    if (muted != m_muted) {
        m_muted = muted;
        Q_EMIT mutedChanged();
        Q_EMIT iconNameChanged();
    }
}

void VolumeController::toggleMuted()
{
    setMuted(!m_muted);
}

QString VolumeController::deviceName() const
{
    return m_deviceName;
}

void VolumeController::setDeviceName(const QString &name)
{
    if (m_deviceName == name) {
        return;
    }
    m_deviceName = name;
    Q_EMIT deviceNameChanged();
}

QString VolumeController::iconName() const
{
    if (!m_available || m_muted || percent() == 0) {
        return QStringLiteral("audio-volume-muted-symbolic");
    }
    if (percent() < 34) {
        return QStringLiteral("audio-volume-low-symbolic");
    }
    if (percent() < 67) {
        return QStringLiteral("audio-volume-medium-symbolic");
    }
    return QStringLiteral("audio-volume-high-symbolic");
}

#include "moc_volumecontroller.cpp"
