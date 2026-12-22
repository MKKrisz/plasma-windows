/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

#pragma once

#include <QImage>
#include <QObject>
#include <QString>
#include <QTimer>

#include <memory>
#include <vector>

#include <windows.h>

class QDBusServiceWatcher;
class Snibridge;

// Payload of a Shell_NotifyIcon call as it arrives in WM_COPYDATA: the
// 32-bit layout of NOTIFYICONDATAW, whatever the bitness of the app.
struct TrayIconData
{
    DWORD cbSize;
    DWORD hWnd;
    DWORD uID;
    DWORD uFlags;
    DWORD uCallbackMessage;
    DWORD hIcon;
    wchar_t szTip[128];
    DWORD dwState;
    DWORD dwStateMask;
    wchar_t szInfo[256];
    DWORD uVersion;
    wchar_t szInfoTitle[64];
    DWORD dwInfoFlags;
    GUID guidItem;
    DWORD hBalloonIcon;
};
static_assert(sizeof(TrayIconData) == 956);

// Payload of a Shell_NotifyIconGetRect call.
struct TrayIconIdentifier
{
    DWORD magic;
    DWORD message; // 1: wants left/top, 2: wants right/bottom
    DWORD cbSize;
    DWORD padding;
    DWORD hWnd;
    DWORD uID;
    GUID guidItem;
};
static_assert(sizeof(TrayIconIdentifier) == 40);

// Payload of an SHAppBarMessage call (shell32's APPBARMSGDATA, the same
// layout for 32-bit and 64-bit apps).
struct AppBarMessage
{
    DWORD cbSize;
    DWORD hWnd;
    DWORD uCallbackMessage;
    DWORD uEdge;
    RECT rc;
    LONGLONG lParam;
    DWORD message; // ABM_*
    DWORD padding;
    LONGLONG sharedMemory;
    DWORD sourceProcessId;
    DWORD padding2;
};
static_assert(sizeof(AppBarMessage) == 64);

// Shows the notification area icons of Windows apps in Plasma's system tray.
//
// shell32 delivers Shell_NotifyIcon calls to the topmost window of class
// Shell_TrayWnd. This class owns such a window above Explorer's taskbar,
// keeps a table of the icons, publishes each as a StatusNotifierItem
// (Snibridge) and sends clicks back to the app. Everything received is also
// passed on to Explorer when it is running, so its own tray and its appbar
// bookkeeping (the Plasma panel's reserved space) keep working.
class WindowsTrayHost : public QObject
{
    Q_OBJECT

public:
    explicit WindowsTrayHost(QObject *parent = nullptr);
    ~WindowsTrayHost() override;

    bool start();

private:
    struct TrayIcon
    {
        HWND hwnd = nullptr;
        bool hwndSeen = false; // hwnd was a live window at some point
        UINT uID = 0;
        GUID guid{};
        UINT callbackMessage = 0;
        UINT version = 0;
        bool hidden = false;
        QString tip;
        QImage image;
        QImage programImage; // stand-in while the app gives no picture
        QString program;
        QString itemId;
        QString appName;
        RECT rect{}; // where it was last clicked
        ULONGLONG lastLeftClick = 0;
        ULONGLONG lastClick = 0;
        Snibridge *bridge = nullptr;
    };

    enum class Button {
        Left,
        Middle,
        Right,
    };

    static LRESULT CALLBACK trayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handleCopyData(WPARAM wp, LPARAM lp);
    bool handleTrayMessage(DWORD message, const TrayIconData &data);
    LRESULT handleGetRect(const TrayIconIdentifier &identifier) const;
    LRESULT filterAppBarAnswer(DWORD message, LRESULT answer);

    HWND explorerTray();
    LRESULT forwardToExplorer(UINT msg, WPARAM wp, LPARAM lp);
    void keepOnTop();
    void copyExplorerPlacement();

    TrayIcon *findIcon(HWND hwnd, UINT uID, const GUID &guid) const;
    void removeIcon(TrayIcon *icon);
    void identify(TrayIcon &icon) const;
    void removeDeadIcons();
    void scheduleSync();
    void syncBridges();
    void click(TrayIcon *icon, Button button);

    HWND m_trayWnd = nullptr;
    HWND m_notifyWnd = nullptr;
    HWND m_explorerTray = nullptr;
    QTimer m_topmostTimer;
    QTimer m_cleanupTimer;
    QTimer m_syncTimer;
    QDBusServiceWatcher *m_watcherWatcher = nullptr;
    std::vector<std::unique_ptr<TrayIcon>> m_icons;
};
