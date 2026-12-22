/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

// trayhost - shows Windows notification area icons in Plasma's system tray.
//
// Started by tools\plasma-common.cmd before plasmashell, exits with it.

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QTimer>

#include <windows.h>
#include <tlhelp32.h>

#include "log.h"
#include "windowstrayhost.h"

namespace
{
QFile s_logFile;

void openLog()
{
    const QString dir = qEnvironmentVariable("LOCALAPPDATA") + QStringLiteral("/plasma-win-session");
    QDir().mkpath(dir);
    s_logFile.setFileName(dir + QStringLiteral("/trayhost.log"));
    s_logFile.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text);
}

HANDLE openPlasmashell()
{
    HANDLE process = nullptr;
    const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) {
        return nullptr;
    }
    PROCESSENTRY32W entry{};
    entry.dwSize = sizeof(entry);
    for (BOOL ok = Process32FirstW(snapshot, &entry); ok && !process; ok = Process32NextW(snapshot, &entry)) {
        if (_wcsicmp(entry.szExeFile, L"plasmashell.exe") == 0) {
            process = OpenProcess(SYNCHRONIZE, FALSE, entry.th32ProcessID);
        }
    }
    CloseHandle(snapshot);
    return process;
}

// Quits when plasmashell has been gone for a while (it may just be
// restarting), or when the session bus went away: a new session has a new one.
class SessionMonitor : public QObject
{
public:
    SessionMonitor()
    {
        // The session script starts us first, so allow for a slow start.
        m_deadline = GetTickCount64() + 120000;
        m_timer.setInterval(2000);
        connect(&m_timer, &QTimer::timeout, this, [this] {
            check();
        });
        m_timer.start();
    }

private:
    void check()
    {
        if (!QDBusConnection::sessionBus().isConnected()) {
            logLine(QStringLiteral("the session bus is gone, exiting"));
            QCoreApplication::quit();
            return;
        }
        if (m_plasmashell && WaitForSingleObject(m_plasmashell, 0) != WAIT_TIMEOUT) {
            CloseHandle(m_plasmashell);
            m_plasmashell = nullptr;
            m_deadline = GetTickCount64() + 5000;
        }
        if (!m_plasmashell) {
            m_plasmashell = openPlasmashell();
        }
        if (!m_plasmashell && GetTickCount64() > m_deadline) {
            logLine(QStringLiteral("plasmashell is not running, exiting"));
            QCoreApplication::quit();
        }
    }

    QTimer m_timer;
    HANDLE m_plasmashell = nullptr;
    ULONGLONG m_deadline = 0;
};
} // namespace

void logLine(const QString &line)
{
    if (s_logFile.isOpen()) {
        s_logFile.write((QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss.zzz ")) + line + QLatin1Char('\n')).toUtf8());
        s_logFile.flush();
    }
}

int main(int argc, char **argv)
{
    // Real pixels for the mouse position we hand to the apps.
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

    QCoreApplication app(argc, argv);

    // One at a time. The one of the previous session may still be closing.
    const HANDLE mutex = CreateMutexW(nullptr, FALSE, L"Local\\PlasmaTrayHost");
    const DWORD wait = WaitForSingleObject(mutex, 10000);
    if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) {
        return 0;
    }

    openLog();
    if (!QDBusConnection::sessionBus().isConnected()) {
        logLine(QStringLiteral("no session bus, exiting"));
        return 1;
    }

    WindowsTrayHost host;
    if (!host.start()) {
        return 1;
    }
    SessionMonitor monitor;
    return app.exec();
}
