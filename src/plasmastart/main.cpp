/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

// plasma-start - runs tools\plasma-session.ps1 of the installed copy without a
// console window. Used by the shortcuts and by the task that starts Plasma at
// sign-in (tools\package\autostart.ps1).
//
//   plasma-start.exe          start Plasma
//   plasma-start.exe Stop     close it
//
// Exits as soon as the script runs; the script looks after the session.

#include <windows.h>

#include <cwchar>
#include <string>

namespace
{
// The sign-in task can run before Explorer has its taskbar. The tray icon
// bridge and the taskbar helper need it, so give it a while.
void waitForTaskbar()
{
    for (int i = 0; i < 600 && !FindWindowW(L"Shell_TrayWnd", nullptr); ++i) {
        Sleep(100);
    }
}

int fail(const std::wstring &text)
{
    MessageBoxW(nullptr, text.c_str(), L"Plasma", MB_OK | MB_ICONWARNING);
    return 1;
}
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR arguments, int)
{
    wchar_t buffer[MAX_PATH];
    const DWORD length = GetModuleFileNameW(nullptr, buffer, MAX_PATH);
    if (!length || length == MAX_PATH) {
        return fail(L"plasma-start.exe is in a folder with a path that is too long.");
    }
    // <root>\bin\plasma-start.exe
    std::wstring root(buffer, length);
    for (int i = 0; i < 2; ++i) {
        root.erase(root.find_last_of(L'\\'));
    }
    const std::wstring script = root + L"\\tools\\plasma-session.ps1";
    if (GetFileAttributesW(script.c_str()) == INVALID_FILE_ATTRIBUTES) {
        return fail(L"Not found: " + script);
    }

    const UINT systemLength = GetSystemDirectoryW(buffer, MAX_PATH);
    if (!systemLength || systemLength >= MAX_PATH) {
        return 1;
    }
    const std::wstring powershell = std::wstring(buffer, systemLength) + L"\\WindowsPowerShell\\v1.0\\powershell.exe";

    const bool stop = _wcsicmp(arguments, L"Stop") == 0;
    if (!stop) {
        waitForTaskbar();
    }

    std::wstring command = L"\"" + powershell + L"\" -NoProfile -ExecutionPolicy Bypass -File \"" + script + L"\" -Action " + (stop ? L"Stop" : L"Start");
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION process{};
    // The priority is given because tasks run below normal by default, and
    // everything started from here would inherit that.
    if (!CreateProcessW(powershell.c_str(),
                        command.data(),
                        nullptr,
                        nullptr,
                        FALSE,
                        CREATE_NO_WINDOW | NORMAL_PRIORITY_CLASS,
                        nullptr,
                        root.c_str(),
                        &startup,
                        &process)) {
        return fail(L"Windows did not allow PowerShell to start (error " + std::to_wstring(GetLastError()) + L").");
    }
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    return 0;
}
