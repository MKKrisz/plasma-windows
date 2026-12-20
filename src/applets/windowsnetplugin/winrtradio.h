/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

// Plain C++ front end for the WinRT parts (radios, Bluetooth devices).
// winrtradio.cpp is the only file that includes C++/WinRT headers, so they
// never meet Qt's macros. All functions block, so call them from a worker
// thread (RadioWorker in radioworker.h does that), never the GUI thread.

#include <string>
#include <vector>

namespace WinRtRadio
{

enum class Kind { WiFi, Bluetooth };

enum class State {
    Missing, // no such radio (no adapter, or adapter disabled in Device Manager)
    On,
    Off, // switched off in software (quick settings, airplane mode)
    HardwareOff, // physical switch
};

struct BluetoothDevice {
    std::wstring id;
    std::wstring name;
    std::wstring address; // "aa:bb:cc:dd:ee:ff" when known, used to merge classic + LE entries
    bool connected = false;
    bool lowEnergy = false;
    int codMajor = -1; // Bluetooth class of device, classic devices only
    int codMinor = -1;
    int leAppearance = -1; // GATT appearance, LE devices only
};

// Drops cached device objects (call when the radio goes off).
void clearDeviceCache();

// Initialises the calling thread as a multi-threaded apartment.
void initThread();
void uninitThread();

State radioState(Kind kind);
// Returns false when Windows refused (access denied, no radio). For Wi-Fi
// it falls back to the Native Wifi API's software radio switch. 'log' gets
// a short description of what was tried, for the debug log.
bool setRadioState(Kind kind, bool on, std::wstring *log = nullptr);

// Wi-Fi software+hardware radio state from the Native Wifi API. More
// reliable than Windows.Devices.Radios for reading (no async, no caching).
State wlanRadioState();

// Paired Bluetooth devices (classic and LE), with their connection state.
std::vector<BluetoothDevice> pairedBluetoothDevices();

}
