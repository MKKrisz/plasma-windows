/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

// Small Core Audio helpers shared by the volume models. Only included from
// .cpp files (pulls in the Windows headers).

#include <QString>

#include <windows.h>

#include <objbase.h>

#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <propidl.h>

namespace AudioUtil
{
// PKEY_Device_FriendlyName: "Speakers (Realtek(R) Audio)"
inline const PROPERTYKEY kFriendlyName = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};
// PKEY_Device_DeviceDesc: "Speakers"
inline const PROPERTYKEY kDeviceDesc = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 2};

QString stringProperty(IMMDevice *device, const PROPERTYKEY &key);
QString deviceId(IMMDevice *device);

// Default endpoint id for a data flow (eRender / eCapture), empty if none.
QString defaultDeviceId(IMMDeviceEnumerator *enumerator, EDataFlow flow);

// Make a device the default for all roles, like the Sound control panel.
// Uses the undocumented but long-stable IPolicyConfig interface.
bool setDefaultDevice(const QString &id);

// Release a COM pointer and null it.
template<typename T>
void release(T *&p)
{
    if (p) {
        p->Release();
        p = nullptr;
    }
}
}
