/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "audioutil.h"

#include <mmreg.h>

namespace
{
// IPolicyConfig (Windows 7 and later). Not in the SDK; the vtable layout is
// the one EarTrumpet, SoundSwitch and others have used for years.
struct DeviceShareMode;

MIDL_INTERFACE("f8679f50-850a-41cf-9c72-430f290290c8")
IPolicyConfig : public IUnknown
{
public:
    virtual HRESULT STDMETHODCALLTYPE GetMixFormat(PCWSTR, WAVEFORMATEX **) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetDeviceFormat(PCWSTR, INT, WAVEFORMATEX **) = 0;
    virtual HRESULT STDMETHODCALLTYPE ResetDeviceFormat(PCWSTR) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetDeviceFormat(PCWSTR, WAVEFORMATEX *, WAVEFORMATEX *) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetProcessingPeriod(PCWSTR, INT, PINT64, PINT64) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetProcessingPeriod(PCWSTR, PINT64) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetShareMode(PCWSTR, DeviceShareMode *) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetShareMode(PCWSTR, DeviceShareMode *) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetPropertyValue(PCWSTR, const PROPERTYKEY &, PROPVARIANT *) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetPropertyValue(PCWSTR, const PROPERTYKEY &, PROPVARIANT *) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetDefaultEndpoint(PCWSTR wszDeviceId, ERole eRole) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetEndpointVisibility(PCWSTR, INT) = 0;
};

// CPolicyConfigClient
const CLSID kPolicyConfigClient = {0x870af99c, 0x171d, 0x4f9e, {0xaf, 0x0d, 0xe6, 0x3d, 0xf4, 0x0c, 0x2b, 0xc9}};
const IID kPolicyConfigIid = {0xf8679f50, 0x850a, 0x41cf, {0x9c, 0x72, 0x43, 0x0f, 0x29, 0x02, 0x90, 0xc8}};
}

namespace AudioUtil
{
QString stringProperty(IMMDevice *device, const PROPERTYKEY &key)
{
    QString result;
    IPropertyStore *store = nullptr;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store)) && store) {
        PROPVARIANT value;
        PropVariantInit(&value);
        if (SUCCEEDED(store->GetValue(key, &value)) && value.vt == VT_LPWSTR && value.pwszVal) {
            result = QString::fromWCharArray(value.pwszVal);
        }
        PropVariantClear(&value);
        store->Release();
    }
    return result;
}

QString deviceId(IMMDevice *device)
{
    QString id;
    LPWSTR raw = nullptr;
    if (SUCCEEDED(device->GetId(&raw)) && raw) {
        id = QString::fromWCharArray(raw);
        CoTaskMemFree(raw);
    }
    return id;
}

QString defaultDeviceId(IMMDeviceEnumerator *enumerator, EDataFlow flow)
{
    if (!enumerator) {
        return {};
    }
    IMMDevice *device = nullptr;
    if (FAILED(enumerator->GetDefaultAudioEndpoint(flow, eConsole, &device)) || !device) {
        return {};
    }
    const QString id = deviceId(device);
    device->Release();
    return id;
}

bool setDefaultDevice(const QString &id)
{
    IPolicyConfig *config = nullptr;
    if (FAILED(CoCreateInstance(kPolicyConfigClient, nullptr, CLSCTX_ALL, kPolicyConfigIid, reinterpret_cast<void **>(&config))) || !config) {
        return false;
    }
    const std::wstring wid = id.toStdWString();
    bool ok = true;
    for (ERole role : {eConsole, eMultimedia, eCommunications}) {
        ok = SUCCEEDED(config->SetDefaultEndpoint(wid.c_str(), role)) && ok;
    }
    config->Release();
    return ok;
}
}
