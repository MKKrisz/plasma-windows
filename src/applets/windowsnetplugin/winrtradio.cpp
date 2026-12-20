/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "winrtradio.h"

#include <windows.h>

#include <wlanapi.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Devices.Bluetooth.h>
#include <winrt/Windows.Devices.Enumeration.h>
#include <winrt/Windows.Devices.Radios.h>

#include <chrono>
#include <cwctype>
#include <map>

using namespace winrt;
using namespace winrt::Windows::Devices::Bluetooth;
using namespace winrt::Windows::Devices::Enumeration;
using namespace winrt::Windows::Devices::Radios;
using namespace winrt::Windows::Foundation;
using namespace winrt::Windows::Foundation::Collections;

namespace WinRtRadio
{

namespace
{
using namespace std::chrono_literals;

// Waits at most 'timeout' for an async call. Some calls (FromIdAsync for a
// paired device that is out of range) can hang for about a minute, which
// would freeze everything queued behind them.
template<typename Op>
auto waitFor(Op op, std::chrono::milliseconds timeout) -> decltype(op.GetResults())
{
    if (op.wait_for(timeout) != AsyncStatus::Completed) {
        op.Cancel();
        return nullptr;
    }
    return op.GetResults();
}

RadioKind toRadioKind(Kind kind)
{
    return kind == Kind::WiFi ? RadioKind::WiFi : RadioKind::Bluetooth;
}

// The first radio of the kind; machines with two Wi-Fi cards are rare and
// Windows' own quick settings only switches the first one too.
Radio findRadio(Kind kind)
{
    const auto radios = waitFor(Radio::GetRadiosAsync(), 3000ms);
    if (!radios) {
        return nullptr;
    }
    for (const auto &radio : radios) {
        if (radio.Kind() == toRadioKind(kind)) {
            return radio;
        }
    }
    return nullptr;
}

int intProperty(const IMapView<hstring, IInspectable> &props, const wchar_t *key)
{
    if (!props.HasKey(key)) {
        return -1;
    }
    const auto value = props.Lookup(key);
    if (!value) {
        return -1;
    }
    if (auto v = value.try_as<IReference<uint16_t>>()) {
        return v.Value();
    }
    if (auto v = value.try_as<IReference<uint32_t>>()) {
        return static_cast<int>(v.Value());
    }
    if (auto v = value.try_as<IReference<uint8_t>>()) {
        return v.Value();
    }
    if (auto v = value.try_as<IReference<int32_t>>()) {
        return v.Value();
    }
    return -1;
}

bool boolProperty(const IMapView<hstring, IInspectable> &props, const wchar_t *key)
{
    if (!props.HasKey(key)) {
        return false;
    }
    const auto value = props.Lookup(key);
    if (auto v = value ? value.try_as<IReference<bool>>() : nullptr) {
        return v.Value();
    }
    return false;
}

std::wstring stringProperty(const IMapView<hstring, IInspectable> &props, const wchar_t *key)
{
    if (!props.HasKey(key)) {
        return {};
    }
    const auto value = props.Lookup(key);
    if (auto v = value ? value.try_as<IReference<hstring>>() : nullptr) {
        return std::wstring(v.Value());
    }
    return {};
}

DeviceInformationCollection findPaired(const wchar_t *protocolId, const std::vector<hstring> &extraProps)
{
    std::wstring aqs = L"System.Devices.Aep.ProtocolId:=\"";
    aqs += protocolId;
    aqs += L"\" AND System.Devices.Aep.IsPaired:=System.StructuredQueryType.Boolean#True";

    std::vector<hstring> props = {
        L"System.Devices.Aep.IsConnected",
        L"System.Devices.Aep.DeviceAddress",
    };
    try {
        auto withExtra = props;
        withExtra.insert(withExtra.end(), extraProps.begin(), extraProps.end());
        return waitFor(DeviceInformation::FindAllAsync(aqs, single_threaded_vector(std::move(withExtra)), DeviceInformationKind::AssociationEndpoint), 5000ms);
    } catch (const hresult_error &) {
        // An unknown property name makes the whole query fail; try again
        // with the basic ones only.
        return waitFor(DeviceInformation::FindAllAsync(aqs, single_threaded_vector(std::move(props)), DeviceInformationKind::AssociationEndpoint), 5000ms);
    }
}

// Device objects keep their ConnectionStatus up to date by themselves, so
// they are created once per paired device and kept (worker thread only).
std::map<std::wstring, winrt::Windows::Devices::Bluetooth::BluetoothDevice> g_classic;
std::map<std::wstring, BluetoothLEDevice> g_le;
// Devices whose object could not be created; retried after a while.
std::map<std::wstring, std::chrono::steady_clock::time_point> g_failed;

bool recentlyFailed(const std::wstring &id)
{
    const auto it = g_failed.find(id);
    return it != g_failed.end() && std::chrono::steady_clock::now() - it->second < 120s;
}

bool isConnectedNow(const std::wstring &id, bool lowEnergy)
{
    try {
        if (lowEnergy) {
            auto it = g_le.find(id);
            if (it == g_le.end()) {
                if (recentlyFailed(id)) {
                    return false;
                }
                auto dev = waitFor(BluetoothLEDevice::FromIdAsync(id), 1500ms);
                if (!dev) {
                    g_failed[id] = std::chrono::steady_clock::now();
                    return false;
                }
                it = g_le.emplace(id, dev).first;
            }
            return it->second.ConnectionStatus() == BluetoothConnectionStatus::Connected;
        }
        auto it = g_classic.find(id);
        if (it == g_classic.end()) {
            if (recentlyFailed(id)) {
                return false;
            }
            auto dev = waitFor(winrt::Windows::Devices::Bluetooth::BluetoothDevice::FromIdAsync(id), 1500ms);
            if (!dev) {
                g_failed[id] = std::chrono::steady_clock::now();
                return false;
            }
            it = g_classic.emplace(id, dev).first;
        }
        return it->second.ConnectionStatus() == BluetoothConnectionStatus::Connected;
    } catch (const hresult_error &) {
        return false;
    }
}

std::wstring normalizedAddress(std::wstring address)
{
    for (auto &c : address) {
        c = towlower(c);
        if (c == L'-') {
            c = L':';
        }
    }
    return address;
}
}

void initThread()
{
    try {
        init_apartment(apartment_type::multi_threaded);
    } catch (const hresult_error &) {
        // Already initialised in another mode; WinRT calls still work.
    }
}

void uninitThread()
{
    uninit_apartment();
}

State radioState(Kind kind)
{
    try {
        const auto radio = findRadio(kind);
        if (!radio) {
            return State::Missing;
        }
        switch (radio.State()) {
        case RadioState::On:
            return State::On;
        case RadioState::Off:
            return State::Off;
        case RadioState::Disabled:
            return State::HardwareOff;
        default:
            return State::Missing;
        }
    } catch (const hresult_error &) {
        return State::Missing;
    }
}

namespace
{
bool setWlanRadio(bool on, std::wstring *log)
{
    DWORD version = 0;
    HANDLE handle = nullptr;
    if (WlanOpenHandle(2, nullptr, &version, &handle) != ERROR_SUCCESS) {
        if (log) {
            *log += L" wlan:no-handle";
        }
        return false;
    }
    bool ok = false;
    PWLAN_INTERFACE_INFO_LIST list = nullptr;
    if (WlanEnumInterfaces(handle, nullptr, &list) == ERROR_SUCCESS && list) {
        for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
            DWORD size = 0;
            PWLAN_RADIO_STATE current = nullptr;
            DWORD phys = 1;
            if (WlanQueryInterface(handle, &list->InterfaceInfo[i].InterfaceGuid, wlan_intf_opcode_radio_state, nullptr, &size,
                                   reinterpret_cast<PVOID *>(&current), nullptr)
                    == ERROR_SUCCESS
                && current) {
                phys = current->dwNumberOfPhys;
                WlanFreeMemory(current);
            }
            for (DWORD phy = 0; phy < phys; ++phy) {
                WLAN_PHY_RADIO_STATE state{};
                state.dwPhyIndex = phy;
                state.dot11SoftwareRadioState = on ? dot11_radio_state_on : dot11_radio_state_off;
                const DWORD rc = WlanSetInterface(handle, &list->InterfaceInfo[i].InterfaceGuid, wlan_intf_opcode_radio_state, sizeof(state), &state, nullptr);
                if (log) {
                    *log += L" wlan:set=" + std::to_wstring(rc);
                }
                ok = ok || rc == ERROR_SUCCESS;
            }
        }
        WlanFreeMemory(list);
    }
    WlanCloseHandle(handle, nullptr);
    return ok;
}
}

bool setRadioState(Kind kind, bool on, std::wstring *log)
{
    bool ok = false;
    try {
        const auto access = Radio::RequestAccessAsync().get();
        if (log) {
            *log += L"access=" + std::to_wstring(static_cast<int>(access));
        }
        if (access == RadioAccessStatus::Allowed) {
            const auto radios = Radio::GetRadiosAsync().get();
            for (const auto &radio : radios) {
                if (radio.Kind() != toRadioKind(kind)) {
                    continue;
                }
                const auto result = radio.SetStateAsync(on ? RadioState::On : RadioState::Off).get();
                if (log) {
                    *log += L" radio[" + std::wstring(radio.Name()) + L"]=" + std::to_wstring(static_cast<int>(result));
                }
                ok = ok || result == RadioAccessStatus::Allowed;
            }
        }
    } catch (const hresult_error &e) {
        if (log) {
            *log += L" winrt-error=" + std::to_wstring(static_cast<uint32_t>(e.code()));
        }
    }
    if (!ok && kind == Kind::WiFi) {
        ok = setWlanRadio(on, log);
    }
    return ok;
}

State wlanRadioState()
{
    DWORD version = 0;
    HANDLE handle = nullptr;
    if (WlanOpenHandle(2, nullptr, &version, &handle) != ERROR_SUCCESS) {
        return State::Missing;
    }
    State result = State::Missing;
    PWLAN_INTERFACE_INFO_LIST list = nullptr;
    if (WlanEnumInterfaces(handle, nullptr, &list) == ERROR_SUCCESS && list) {
        for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
            DWORD size = 0;
            PWLAN_RADIO_STATE state = nullptr;
            if (WlanQueryInterface(handle, &list->InterfaceInfo[i].InterfaceGuid, wlan_intf_opcode_radio_state, nullptr, &size,
                                   reinterpret_cast<PVOID *>(&state), nullptr)
                    != ERROR_SUCCESS
                || !state) {
                continue;
            }
            for (DWORD p = 0; p < state->dwNumberOfPhys; ++p) {
                const auto &phy = state->PhyRadioState[p];
                if (phy.dot11HardwareRadioState == dot11_radio_state_off) {
                    if (result == State::Missing) {
                        result = State::HardwareOff;
                    }
                } else if (phy.dot11SoftwareRadioState == dot11_radio_state_on) {
                    result = State::On;
                } else if (result != State::On) {
                    result = State::Off;
                }
            }
            WlanFreeMemory(state);
        }
        WlanFreeMemory(list);
    }
    WlanCloseHandle(handle, nullptr);
    return result;
}

void clearDeviceCache()
{
    g_classic.clear();
    g_le.clear();
    g_failed.clear();
}

std::vector<WinRtRadio::BluetoothDevice> pairedBluetoothDevices()
{
    std::vector<WinRtRadio::BluetoothDevice> result;
    std::map<std::wstring, size_t> byAddress;

    auto add = [&](const DeviceInformation &info, bool lowEnergy) {
        const auto props = info.Properties();
        WinRtRadio::BluetoothDevice dev;
        dev.id = std::wstring(info.Id());
        dev.name = std::wstring(info.Name());
        dev.address = normalizedAddress(stringProperty(props, L"System.Devices.Aep.DeviceAddress"));
        // The AEP property lags behind (sometimes by minutes); the device
        // object's ConnectionStatus is live.
        dev.connected = isConnectedNow(dev.id, lowEnergy) || boolProperty(props, L"System.Devices.Aep.IsConnected");
        dev.lowEnergy = lowEnergy;
        if (lowEnergy) {
            dev.leAppearance = intProperty(props, L"System.Devices.Aep.Bluetooth.Le.Appearance");
        } else {
            dev.codMajor = intProperty(props, L"System.Devices.Aep.Bluetooth.Cod.Major");
            dev.codMinor = intProperty(props, L"System.Devices.Aep.Bluetooth.Cod.Minor");
        }
        if (dev.name.empty()) {
            return;
        }

        // Dual-mode devices (most headphones) are paired twice, once per
        // protocol. Show them once, connected if either half is.
        if (!dev.address.empty()) {
            const auto it = byAddress.find(dev.address);
            if (it != byAddress.end()) {
                auto &existing = result[it->second];
                existing.connected = existing.connected || dev.connected;
                if (existing.codMajor < 0 && dev.codMajor >= 0) {
                    existing.codMajor = dev.codMajor;
                    existing.codMinor = dev.codMinor;
                }
                if (existing.leAppearance < 0 && dev.leAppearance >= 0) {
                    existing.leAppearance = dev.leAppearance;
                }
                return;
            }
            byAddress[dev.address] = result.size();
        }
        result.push_back(std::move(dev));
    };

    try {
        const auto classic = findPaired(L"{e0cbf06c-cd8b-4647-bb8a-263b43f0f974}",
                                        {L"System.Devices.Aep.Bluetooth.Cod.Major", L"System.Devices.Aep.Bluetooth.Cod.Minor"});
        if (classic) {
            for (const auto &info : classic) {
                add(info, false);
            }
        }
    } catch (const hresult_error &) {
    }
    try {
        const auto le = findPaired(L"{bb7bb05e-5972-42b5-94fc-76eaa7084d49}", {L"System.Devices.Aep.Bluetooth.Le.Appearance"});
        if (le) {
            for (const auto &info : le) {
                add(info, true);
            }
        }
    } catch (const hresult_error &) {
    }
    return result;
}

}
