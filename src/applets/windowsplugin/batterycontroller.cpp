/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "batterycontroller.h"

#include <QtGlobal>

#include <windows.h>

#include <winioctl.h>

#include <powrprof.h>
#include <setupapi.h>
#include <batclass.h>

#include <memory>

namespace
{
// Power mode overlays (Settings > System > Power > Power mode).
const GUID kOverlayEfficiency = {0x961cc777, 0x2547, 0x4f9d, {0x81, 0x74, 0x7d, 0x86, 0x18, 0x1b, 0x8a, 0x7a}};
const GUID kOverlayBalanced = {0x00000000, 0x0000, 0x0000, {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00}};
const GUID kOverlayPerformance = {0xded574b5, 0x45a0, 0x4f42, {0x87, 0x37, 0x46, 0x34, 0x5c, 0x09, 0xc2, 0x38}};
// Windows 10's "Better battery", still reported by some machines.
const GUID kOverlayBetterBattery = {0x3af9b8d9, 0x7c97, 0x431d, {0xad, 0x78, 0x34, 0xa8, 0xbf, 0xea, 0x43, 0x9f}};

// GUID_DEVICE_BATTERY (batclass.h declares it without defining it).
const GUID kBatteryInterface = {0x72631e54, 0x78a4, 0x11d0, {0xbc, 0xf7, 0x00, 0xaa, 0x00, 0xb7, 0xb3, 0x2a}};

using GetOverlayFn = DWORD(WINAPI *)(GUID *);
using SetOverlayFn = DWORD(WINAPI *)(GUID);

struct OverlayApi {
    GetOverlayFn get = nullptr;
    GetOverlayFn getActual = nullptr;
    SetOverlayFn set = nullptr;

    OverlayApi()
    {
        // powrprof.dll is linked, so normally it is already loaded.
        HMODULE dll = GetModuleHandleW(L"powrprof.dll");
        if (!dll) {
            dll = LoadLibraryW(L"powrprof.dll");
        }
        if (dll) {
            get = reinterpret_cast<GetOverlayFn>(GetProcAddress(dll, "PowerGetEffectiveOverlayScheme"));
            getActual = reinterpret_cast<GetOverlayFn>(GetProcAddress(dll, "PowerGetActualOverlayScheme"));
            set = reinterpret_cast<SetOverlayFn>(GetProcAddress(dll, "PowerSetActiveOverlayScheme"));
        }
    }

    // Effective overlay first, the user-chosen ("actual") one as fallback.
    DWORD read(GUID *overlay) const
    {
        DWORD rc = get ? get(overlay) : ERROR_PROC_NOT_FOUND;
        if (rc != ERROR_SUCCESS && getActual) {
            rc = getActual(overlay);
        }
        return rc;
    }
};

const OverlayApi &overlayApi()
{
    static const OverlayApi api;
    return api;
}

}

BatteryController::BatteryController(QObject *parent)
    : QObject(parent)
{
    connect(&m_timer, &QTimer::timeout, this, &BatteryController::refresh);
    m_timer.start(5000);
    refresh();
    refreshHealth();
}

// Battery wear like powerdevil's "Battery Health": sum of full charge
// capacities over sum of design capacities of all system batteries
// (IOCTL_BATTERY_QUERY_INFORMATION, as in Microsoft's battery sample).
void BatteryController::refreshHealth()
{
    unsigned long long design = 0;
    unsigned long long full = 0;

    HDEVINFO devices = SetupDiGetClassDevsW(&kBatteryInterface, nullptr, nullptr, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (devices != INVALID_HANDLE_VALUE) {
        for (DWORD i = 0; i < 8; ++i) {
            SP_DEVICE_INTERFACE_DATA iface{};
            iface.cbSize = sizeof(iface);
            if (!SetupDiEnumDeviceInterfaces(devices, nullptr, &kBatteryInterface, i, &iface)) {
                break;
            }
            DWORD needed = 0;
            SetupDiGetDeviceInterfaceDetailW(devices, &iface, nullptr, 0, &needed, nullptr);
            if (needed == 0) {
                continue;
            }
            std::unique_ptr<char[]> buffer(new char[needed]);
            auto *detail = reinterpret_cast<SP_DEVICE_INTERFACE_DETAIL_DATA_W *>(buffer.get());
            detail->cbSize = sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W);
            if (!SetupDiGetDeviceInterfaceDetailW(devices, &iface, detail, needed, nullptr, nullptr)) {
                continue;
            }
            HANDLE battery = CreateFileW(detail->DevicePath,
                                         GENERIC_READ | GENERIC_WRITE,
                                         FILE_SHARE_READ | FILE_SHARE_WRITE,
                                         nullptr,
                                         OPEN_EXISTING,
                                         FILE_ATTRIBUTE_NORMAL,
                                         nullptr);
            if (battery == INVALID_HANDLE_VALUE) {
                continue;
            }
            BATTERY_QUERY_INFORMATION query{};
            DWORD wait = 0;
            DWORD out = 0;
            if (DeviceIoControl(battery, IOCTL_BATTERY_QUERY_TAG, &wait, sizeof(wait), &query.BatteryTag, sizeof(query.BatteryTag), &out, nullptr)
                && query.BatteryTag != 0) {
                query.InformationLevel = BatteryInformation;
                BATTERY_INFORMATION info{};
                if (DeviceIoControl(battery, IOCTL_BATTERY_QUERY_INFORMATION, &query, sizeof(query), &info, sizeof(info), &out, nullptr)
                    && (info.Capabilities & BATTERY_SYSTEM_BATTERY) && !(info.Capabilities & BATTERY_IS_SHORT_TERM)
                    && info.DesignedCapacity > 0) {
                    design += info.DesignedCapacity;
                    full += info.FullChargedCapacity;
                }
            }
            CloseHandle(battery);
        }
        SetupDiDestroyDeviceInfoList(devices);
    }

    const int health = design > 0 ? int(qMin<unsigned long long>(100, (full * 100 + design / 2) / design)) : -1;
    if (health != m_healthPercent) {
        m_healthPercent = health;
        Q_EMIT healthChanged();
    }
}

void BatteryController::refresh()
{
    SYSTEM_POWER_STATUS status{};
    if (!GetSystemPowerStatus(&status)) {
        return;
    }

    const bool hasBattery = status.BatteryFlag != 128 && status.BatteryFlag != 255;
    const int percent = status.BatteryLifePercent <= 100 ? status.BatteryLifePercent : -1;
    const bool pluggedIn = status.ACLineStatus != 0; // 1 = online, 255 = unknown (desktop)
    const bool batterySaver = (status.SystemStatusFlag & 1) != 0;

    // Charge rate: positive while charging, negative while discharging (mW).
    SYSTEM_BATTERY_STATE battery{};
    const bool haveBatteryState =
        hasBattery && CallNtPowerInformation(SystemBatteryState, nullptr, 0, &battery, sizeof(battery)) == 0 /* STATUS_SUCCESS */;
    const LONG rate = haveBatteryState ? static_cast<LONG>(battery.Rate) : 0;

    // BatteryFlag 8 = charging. A paused charge (Windows / firmware charge
    // limit, full battery) stays "plugged in" but not "charging".
    const bool charging = hasBattery && pluggedIn && ((status.BatteryFlag & 8) != 0 || rate > 0);

    int remaining = -1;
    if (hasBattery && !pluggedIn && status.BatteryLifeTime != static_cast<DWORD>(-1)) {
        remaining = static_cast<int>(status.BatteryLifeTime / 60);
    } else if (hasBattery && !pluggedIn && haveBatteryState && rate < 0 && battery.RemainingCapacity > 0) {
        // Windows has no estimate yet (just unplugged): use the drain rate.
        const double hours = double(battery.RemainingCapacity) / double(-rate);
        remaining = static_cast<int>(hours * 60.0 + 0.5);
    } else if (charging && haveBatteryState && rate > 0 && battery.MaxCapacity > battery.RemainingCapacity) {
        const double hours = double(battery.MaxCapacity - battery.RemainingCapacity) / double(rate);
        remaining = static_cast<int>(hours * 60.0 + 0.5);
    }

    ChargeState chargeState = NoCharge;
    if (hasBattery) {
        if (charging) {
            chargeState = Charging;
        } else if (!pluggedIn) {
            chargeState = Discharging;
        } else if (percent >= 99) {
            chargeState = FullyCharged;
        }
    }

    const bool changed = chargeState != m_chargeState || hasBattery != m_hasBattery || percent != m_percent || pluggedIn != m_pluggedIn || charging != m_charging
        || remaining != m_remainingMinutes || batterySaver != m_batterySaver;
    m_hasBattery = hasBattery;
    m_percent = percent;
    m_pluggedIn = pluggedIn;
    m_charging = charging;
    m_remainingMinutes = remaining;
    m_batterySaver = batterySaver;
    m_chargeState = chargeState;
    if (changed) {
        Q_EMIT stateChanged();
    }

    refreshPowerMode();

    // Capacity changes slowly: every 10 minutes is plenty.
    if (++m_ticks % 120 == 0) {
        refreshHealth();
    }
}

void BatteryController::refreshPowerMode()
{
    const OverlayApi &api = overlayApi();
    // Available when powrprof exports the overlay API and reports one. (Not
    // tied to the classic Balanced plan: OEM laptops ship their own plan
    // GUIDs and still have the Settings slider.)
    GUID overlay{};
    const DWORD rc = api.read(&overlay);
    const bool available = api.set && rc == ERROR_SUCCESS;

    static bool logged = false;
    if (!logged) {
        logged = true;
        qInfo("plasma-windows battery: power mode API get=%d getActual=%d set=%d rc=%lu",
              api.get != nullptr, api.getActual != nullptr, api.set != nullptr, static_cast<unsigned long>(rc));
    }

    int mode = UnknownMode;
    if (available) {
        if (IsEqualGUID(overlay, kOverlayEfficiency) || IsEqualGUID(overlay, kOverlayBetterBattery)) {
            mode = Efficiency;
        } else if (IsEqualGUID(overlay, kOverlayPerformance)) {
            mode = Performance;
        } else if (IsEqualGUID(overlay, kOverlayBalanced)) {
            mode = Balanced;
        }
    }

    if (available != m_powerModeAvailable || mode != m_powerMode) {
        m_powerModeAvailable = available;
        m_powerMode = mode;
        Q_EMIT powerModeChanged();
    }
}

bool BatteryController::hasBattery() const
{
    return m_hasBattery;
}

int BatteryController::percent() const
{
    return m_percent;
}

bool BatteryController::pluggedIn() const
{
    return m_pluggedIn;
}

bool BatteryController::charging() const
{
    return m_charging;
}

int BatteryController::remainingMinutes() const
{
    return m_remainingMinutes;
}

bool BatteryController::batterySaver() const
{
    return m_batterySaver;
}

QString BatteryController::iconName() const
{
    if (!m_hasBattery) {
        return QStringLiteral("battery-missing-symbolic");
    }
    if (m_percent < 0) {
        return QStringLiteral("battery-missing-symbolic");
    }
    const int level = qBound(0, ((m_percent + 5) / 10) * 10, 100);
    return QStringLiteral("battery-%1%2-symbolic")
        .arg(level, 3, 10, QLatin1Char('0'))
        .arg(m_pluggedIn ? QStringLiteral("-charging") : QString());
}

BatteryController::ChargeState BatteryController::chargeState() const
{
    return m_chargeState;
}

int BatteryController::healthPercent() const
{
    return m_healthPercent;
}

bool BatteryController::sleepInhibited() const
{
    return m_sleepInhibited;
}

void BatteryController::setSleepInhibited(bool inhibited)
{
    if (inhibited == m_sleepInhibited) {
        return;
    }
    // Applies to this (the GUI) thread until changed or plasmashell exits.
    // ES_DISPLAY_REQUIRED keeps the screen on, so Windows also does not
    // reach its idle lock.
    const EXECUTION_STATE state = inhibited ? (ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED) : ES_CONTINUOUS;
    if (SetThreadExecutionState(state) == 0) {
        return;
    }
    m_sleepInhibited = inhibited;
    Q_EMIT sleepInhibitedChanged();
}

bool BatteryController::powerModeAvailable() const
{
    return m_powerModeAvailable;
}

int BatteryController::powerMode() const
{
    return m_powerMode;
}

void BatteryController::setPowerMode(int mode)
{
    const OverlayApi &api = overlayApi();
    if (!m_powerModeAvailable || !api.set) {
        return;
    }
    GUID overlay;
    switch (mode) {
    case Efficiency:
        overlay = kOverlayEfficiency;
        break;
    case Balanced:
        overlay = kOverlayBalanced;
        break;
    case Performance:
        overlay = kOverlayPerformance;
        break;
    default:
        return;
    }
    api.set(overlay);
    refreshPowerMode();
}

#include "moc_batterycontroller.cpp"
