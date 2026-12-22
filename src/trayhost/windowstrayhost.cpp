/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

#include "windowstrayhost.h"

#include <QDBusConnection>
#include <QDBusServiceWatcher>
#include <QFileInfo>
#include <QRegularExpression>

#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <winver.h>

#include <algorithm>
#include <cstring>
#include <cwchar>
#include <iterator>

#include "log.h"
#include "snibridge.h"

namespace
{
WindowsTrayHost *s_self = nullptr;

constexpr wchar_t TrayClass[] = L"Shell_TrayWnd";
constexpr wchar_t NotifyClass[] = L"TrayNotifyWnd";
// Set on our window so that taskbar-hider.ps1 can tell it from Explorer's.
constexpr wchar_t MarkerProperty[] = L"PlasmaTrayHost";
constexpr UINT ForwardTimeoutMs = 4000;

QString hex(quint64 value)
{
    return QStringLiteral("0x") + QString::number(value, 16);
}

QString hex(HWND hwnd)
{
    return hex(quint64(reinterpret_cast<quintptr>(hwnd)));
}

// Window handles are 32 bits wide in the payload and sign-extend.
HWND toHwnd(DWORD value)
{
    return static_cast<HWND>(LongToHandle(static_cast<LONG>(value)));
}

bool isNullGuid(const GUID &guid)
{
    static constexpr GUID null{};
    return IsEqualGUID(guid, null);
}

QString guidToString(const GUID &guid)
{
    wchar_t buffer[40];
    const int length = StringFromGUID2(guid, buffer, 40);
    return length > 0 ? QString::fromWCharArray(buffer, length - 1) : QString();
}

// Explorer's own icons for things that have a Plasma tray item (volume,
// network, battery, Bluetooth) or belong to the Windows taskbar only (security
// flag, Meet Now). The others of this GUID family, such as "Safely remove
// hardware", are useful and stay.
bool isReplacedSystemIcon(const GUID &guid)
{
    // Explorer's Bluetooth icon
    static constexpr GUID bluetooth = {0x6DA68F06, 0x00F1, 0x4E6E, {0x81, 0x58, 0x7F, 0x1F, 0xFD, 0x4F, 0x9D, 0xB9}};
    if (IsEqualGUID(guid, bluetooth)) {
        return true;
    }
    GUID family = guid;
    family.Data1 = 0;
    static constexpr GUID systemFamily = {0, 0x23E3, 0x4229, {0x82, 0xC1, 0xE4, 0x1C, 0xB6, 0x7D, 0x5B, 0x9C}};
    if (!IsEqualGUID(family, systemFamily)) {
        return false;
    }
    switch (guid.Data1) {
    case 0x7820AE73: // volume
    case 0x7820AE74: // network
    case 0x7820AE75: // power
    case 0x7820AE76: // security and maintenance
    case 0x7820AE83: // Meet Now
        return true;
    default:
        return false;
    }
}

QString executableOf(HWND hwnd)
{
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    const HANDLE process = pid ? OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) : nullptr;
    if (!process) {
        return QString();
    }
    std::vector<wchar_t> buffer(32768);
    DWORD size = DWORD(buffer.size());
    const bool ok = QueryFullProcessImageNameW(process, 0, buffer.data(), &size);
    CloseHandle(process);
    return ok ? QString::fromWCharArray(buffer.data(), size) : QString();
}

QImage programIcon(const QString &path)
{
    HICON handle = nullptr;
    if (path.isEmpty() || SHDefExtractIconW(path.toStdWString().c_str(), 0, 0, &handle, nullptr, 32) != S_OK || !handle) {
        return QImage();
    }
    const QImage image = QImage::fromHICON(handle);
    DestroyIcon(handle);
    return image;
}

// "Microsoft Teams" for ms-teams.exe: the name Task Manager shows.
QString fileDescription(const QString &path)
{
    const std::wstring file = path.toStdWString();
    const DWORD size = GetFileVersionInfoSizeW(file.c_str(), nullptr);
    if (!size) {
        return QString();
    }
    std::vector<BYTE> data(size);
    if (!GetFileVersionInfoW(file.c_str(), 0, size, data.data())) {
        return QString();
    }
    struct Translation {
        WORD language;
        WORD codePage;
    };
    Translation *translation = nullptr;
    UINT length = 0;
    if (!VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation", reinterpret_cast<void **>(&translation), &length)
        || length < sizeof(Translation)) {
        return QString();
    }
    const QString key = QStringLiteral("\\StringFileInfo\\%1%2\\FileDescription")
                            .arg(translation->language, 4, 16, QLatin1Char('0'))
                            .arg(translation->codePage, 4, 16, QLatin1Char('0'));
    wchar_t *text = nullptr;
    if (!VerQueryValueW(data.data(), key.toStdWString().c_str(), reinterpret_cast<void **>(&text), &length) || !text || !length) {
        return QString();
    }
    return QString::fromWCharArray(text, qsizetype(wcsnlen(text, length))).trimmed();
}
} // namespace

WindowsTrayHost::WindowsTrayHost(QObject *parent)
    : QObject(parent)
{
    // Collects bursts (an app that adds an icon and then sets its tip, a
    // blinking icon), and keeps D-Bus work out of the app's blocking call.
    m_syncTimer.setSingleShot(true);
    m_syncTimer.setInterval(50);
    connect(&m_syncTimer, &QTimer::timeout, this, &WindowsTrayHost::syncBridges);

    m_topmostTimer.setInterval(100);
    connect(&m_topmostTimer, &QTimer::timeout, this, &WindowsTrayHost::keepOnTop);

    m_cleanupTimer.setInterval(5000);
    connect(&m_cleanupTimer, &QTimer::timeout, this, &WindowsTrayHost::removeDeadIcons);
}

WindowsTrayHost::~WindowsTrayHost()
{
    if (m_trayWnd) {
        RemovePropW(m_trayWnd, MarkerProperty);
        RemovePropW(m_trayWnd, L"TaskbandHWND");
        DestroyWindow(m_trayWnd);
    }
    s_self = nullptr;
}

bool WindowsTrayHost::start()
{
    s_self = this;

    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = trayWndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = TrayClass;
    if (!RegisterClassExW(&wc)) {
        logLine(QStringLiteral("cannot register the tray window class, error %1").arg(GetLastError()));
        return false;
    }
    wc.lpfnWndProc = DefWindowProcW;
    wc.lpszClassName = NotifyClass;
    RegisterClassExW(&wc);

    // Never shown. The title stays empty like Explorer's: some programs
    // search with it.
    m_trayWnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, TrayClass, L"", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, wc.hInstance, nullptr);
    if (!m_trayWnd) {
        logLine(QStringLiteral("cannot create the tray window, error %1").arg(GetLastError()));
        return false;
    }
    SetPropW(m_trayWnd, MarkerProperty, reinterpret_cast<HANDLE>(1));
    // Accept messages from less privileged (sandboxed) apps, as Explorer does.
    ChangeWindowMessageFilterEx(m_trayWnd, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
    m_notifyWnd = CreateWindowExW(0, NotifyClass, nullptr, WS_CHILD, 0, 0, 0, 0, m_trayWnd, nullptr, wc.hInstance, nullptr);
    logLine(QStringLiteral("tray window %1, Explorer's %2").arg(hex(m_trayWnd), hex(explorerTray())));

    m_watcherWatcher = new QDBusServiceWatcher(QStringLiteral("org.kde.StatusNotifierWatcher"),
                                               QDBusConnection::sessionBus(),
                                               QDBusServiceWatcher::WatchForRegistration,
                                               this);
    connect(m_watcherWatcher, &QDBusServiceWatcher::serviceRegistered, this, [this] {
        logLine(QStringLiteral("StatusNotifierWatcher appeared"));
        for (const auto &icon : m_icons) {
            if (icon->bridge) {
                icon->bridge->registerWithWatcher();
            }
        }
    });

    copyExplorerPlacement();
    keepOnTop();
    m_topmostTimer.start();
    m_cleanupTimer.start();

    // Asks all running apps to add their icons again: this is how the ones
    // that started before us show up.
    SendNotifyMessageW(HWND_BROADCAST, RegisterWindowMessageW(L"TaskbarCreated"), 0, 0);
    return true;
}

HWND WindowsTrayHost::explorerTray()
{
    if (m_explorerTray && IsWindow(m_explorerTray)) {
        return m_explorerTray;
    }
    m_explorerTray = nullptr;
    HWND hwnd = nullptr;
    while ((hwnd = FindWindowExW(nullptr, hwnd, TrayClass, nullptr))) {
        if (hwnd != m_trayWnd) {
            m_explorerTray = hwnd;
            break;
        }
    }
    return m_explorerTray;
}

LRESULT WindowsTrayHost::forwardToExplorer(UINT msg, WPARAM wp, LPARAM lp)
{
    const HWND target = explorerTray();
    if (!target) {
        return 0;
    }
    DWORD_PTR result = 0;
    if (!SendMessageTimeoutW(target, msg, wp, lp, SMTO_NORMAL | SMTO_ABORTIFHUNG, ForwardTimeoutMs, &result)) {
        logLine(QStringLiteral("Explorer did not take message %1, error %2").arg(hex(quint64(msg))).arg(GetLastError()));
        return 0;
    }
    return LRESULT(result);
}

// Explorer raises its taskbar now and then (and comes back above us after a
// restart); shell32 talks to whichever Shell_TrayWnd is on top.
void WindowsTrayHost::keepOnTop()
{
    if (FindWindowW(TrayClass, nullptr) == m_trayWnd) {
        return;
    }
    copyExplorerPlacement();
    SetWindowPos(m_trayWnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

// Programs also look up Shell_TrayWnd to learn where the taskbar is, or to
// reach the window behind ITaskbarList. Give them Explorer's answers.
void WindowsTrayHost::copyExplorerPlacement()
{
    const HWND explorer = explorerTray();
    if (!explorer) {
        return;
    }
    RECT tray{};
    if (GetWindowRect(explorer, &tray)) {
        SetWindowPos(m_trayWnd, nullptr, tray.left, tray.top, tray.right - tray.left, tray.bottom - tray.top, SWP_NOACTIVATE | SWP_NOZORDER);
        RECT notify{};
        const HWND explorerNotify = FindWindowExW(explorer, nullptr, NotifyClass, nullptr);
        if (explorerNotify && GetWindowRect(explorerNotify, &notify)) {
            SetWindowPos(m_notifyWnd,
                         nullptr,
                         notify.left - tray.left,
                         notify.top - tray.top,
                         notify.right - notify.left,
                         notify.bottom - notify.top,
                         SWP_NOACTIVATE | SWP_NOZORDER);
        }
    }
    if (const HANDLE taskband = GetPropW(explorer, L"TaskbandHWND")) {
        SetPropW(m_trayWnd, L"TaskbandHWND", taskband);
    }
}

LRESULT CALLBACK WindowsTrayHost::trayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (!s_self || hwnd != s_self->m_trayWnd) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    switch (msg) {
    case WM_COPYDATA:
        return s_self->handleCopyData(wp, lp);
    case WM_WINDOWPOSCHANGING:
        reinterpret_cast<WINDOWPOS *>(lp)->flags &= ~SWP_SHOWWINDOW;
        return 0;
    case WM_COMMAND:
    case WM_SYSCOMMAND:
    case WM_HOTKEY:
        return s_self->forwardToExplorer(msg, wp, lp);
    default:
        break;
    }
    // Private taskbar messages. Registered ones (0xC000 and up) are mostly
    // broadcasts, which Explorer gets by itself.
    if (msg >= WM_USER && msg < 0xC000) {
        if (const HWND explorer = s_self->explorerTray()) {
            if (InSendMessage()) {
                return s_self->forwardToExplorer(msg, wp, lp);
            }
            PostMessageW(explorer, msg, wp, lp);
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT WindowsTrayHost::handleCopyData(WPARAM wp, LPARAM lp)
{
    const auto *copyData = reinterpret_cast<const COPYDATASTRUCT *>(lp);
    if (!copyData || !copyData->lpData) {
        return forwardToExplorer(WM_COPYDATA, wp, lp);
    }
    const auto *bytes = static_cast<const BYTE *>(copyData->lpData);

    bool handled = false;
    if (copyData->dwData == 1 && copyData->cbData > 2 * sizeof(DWORD)) {
        // Shell_NotifyIcon: signature, NIM_* message, icon data.
        DWORD message = 0;
        std::memcpy(&message, bytes + sizeof(DWORD), sizeof(message));
        TrayIconData data{};
        std::memcpy(&data, bytes + 2 * sizeof(DWORD), std::min(sizeof(data), size_t(copyData->cbData) - 2 * sizeof(DWORD)));
        handled = handleTrayMessage(message, data);
    } else if (copyData->dwData == 3 && copyData->cbData >= sizeof(TrayIconIdentifier)) {
        TrayIconIdentifier identifier{};
        std::memcpy(&identifier, bytes, sizeof(identifier));
        if (const LRESULT position = handleGetRect(identifier)) {
            return position;
        }
    }
    // The rest is appbar traffic (dwData 0). The original message is passed
    // on in every case, so Explorer sees exactly what it would without us.
    const LRESULT result = forwardToExplorer(WM_COPYDATA, wp, lp);
    if (copyData->dwData == 0 && copyData->cbData == sizeof(AppBarMessage)) {
        AppBarMessage appBar{};
        std::memcpy(&appBar, bytes, sizeof(appBar));
        return filterAppBarAnswer(appBar.message, result);
    }
    return result ? result : LRESULT(handled);
}

// tools/taskbar-hider.ps1 hides Explorer's taskbar and keeps it on auto-hide
// so that it reserves no space. Windows Terminal, Chromium and Electron apps
// ask for an auto-hide taskbar and then end 2 pixels early when maximized, to
// leave room for the mouse to reveal it: a line of wallpaper above the Plasma
// panel. While the taskbar is hidden there is nothing to reveal, so tell them
// there is none. The hider script itself needs the real state; it sets a
// window property on our window while it asks.
LRESULT WindowsTrayHost::filterAppBarAnswer(DWORD message, LRESULT answer)
{
    const HWND explorer = explorerTray();
    if (!explorer || IsWindowVisible(explorer)) {
        return answer;
    }
    switch (message) {
    case ABM_GETSTATE:
        return GetPropW(m_trayWnd, L"PlasmaRealAppBarState") ? answer : (answer & ~LRESULT(ABS_AUTOHIDE));
    case ABM_GETAUTOHIDEBAR:
    case ABM_GETAUTOHIDEBAREX: {
        // only Explorer's own taskbars; another program's auto-hide bar is real
        wchar_t className[64] = {};
        GetClassNameW(reinterpret_cast<HWND>(answer), className, int(std::size(className)));
        const bool taskbar = !std::wcscmp(className, TrayClass) || !std::wcscmp(className, L"Shell_SecondaryTrayWnd");
        return taskbar ? 0 : answer;
    }
    default:
        return answer;
    }
}

WindowsTrayHost::TrayIcon *WindowsTrayHost::findIcon(HWND hwnd, UINT uID, const GUID &guid) const
{
    const auto it = std::find_if(m_icons.begin(), m_icons.end(), [&](const auto &icon) {
        // The GUID, when both sides have one, is the identity.
        if (!isNullGuid(guid) && !isNullGuid(icon->guid)) {
            return bool(IsEqualGUID(guid, icon->guid));
        }
        return icon->hwnd == hwnd && icon->uID == uID;
    });
    return it == m_icons.end() ? nullptr : it->get();
}

bool WindowsTrayHost::handleTrayMessage(DWORD message, const TrayIconData &data)
{
    const HWND hwnd = toHwnd(data.hWnd);
    const GUID guid = (data.uFlags & NIF_GUID) ? data.guidItem : GUID{};
    if (isReplacedSystemIcon(guid)) {
        return false;
    }
    TrayIcon *icon = findIcon(hwnd, data.uID, guid);

    switch (message) {
    case NIM_ADD:
    case NIM_MODIFY:
        break;
    case NIM_DELETE:
        if (!icon) {
            return false;
        }
        logLine(QStringLiteral("delete %1").arg(icon->itemId));
        removeIcon(icon);
        return true;
    case NIM_SETVERSION:
        if (!icon || data.uVersion > 4) {
            return false;
        }
        icon->version = data.uVersion;
        return true;
    default:
        return false;
    }

    const bool known = icon != nullptr;
    if (!known) {
        // A change to an icon we never saw being added (the app ignores
        // TaskbarCreated) is good enough to show it if it has a picture.
        if (message == NIM_MODIFY && !(data.uFlags & NIF_ICON)) {
            return false;
        }
        if (isNullGuid(guid) && !IsWindow(hwnd)) {
            return false;
        }
        m_icons.push_back(std::make_unique<TrayIcon>());
        icon = m_icons.back().get();
        icon->hwnd = hwnd;
        icon->uID = data.uID;
        icon->guid = guid;
    } else if (IsWindow(hwnd)) {
        // A GUID icon can move to another window (the app was restarted).
        icon->hwnd = hwnd;
        icon->uID = data.uID;
    }
    icon->hwndSeen = icon->hwndSeen || IsWindow(icon->hwnd);

    if (data.uFlags & NIF_MESSAGE) {
        icon->callbackMessage = data.uCallbackMessage;
    }
    if (data.uFlags & NIF_TIP) {
        icon->tip = QString::fromWCharArray(data.szTip, qsizetype(wcsnlen(data.szTip, std::size(data.szTip))));
    }
    if (data.uFlags & NIF_STATE) {
        if (data.dwStateMask & NIS_HIDDEN) {
            icon->hidden = data.dwState & NIS_HIDDEN;
        }
    }
    if (data.uFlags & NIF_ICON) {
        // Copy the picture now: the app may destroy the icon right after
        // its Shell_NotifyIcon call returns.
        icon->image = data.hIcon ? QImage::fromHICON(static_cast<HICON>(LongToHandle(static_cast<LONG>(data.hIcon)))) : QImage();
    }

    if (!known) {
        identify(*icon);
        logLine(QStringLiteral("%1 %2 name=[%3] tip=[%4] hwnd=%5 id=%6 callback=%7 guid=%8 icon=%9x%10 hidden=%11")
                    .arg(message == NIM_ADD ? QStringLiteral("add") : QStringLiteral("add (from a change)"), icon->itemId, icon->appName, icon->tip, hex(icon->hwnd))
                    .arg(icon->uID)
                    .arg(hex(quint64(icon->callbackMessage)), isNullGuid(icon->guid) ? QStringLiteral("-") : guidToString(icon->guid))
                    .arg(icon->image.width())
                    .arg(icon->image.height())
                    .arg(int(icon->hidden)));
    }
    scheduleSync();
    // Like Explorer, refuse to add an icon twice.
    return message == NIM_MODIFY || !known;
}

// Finds the app's name, and an id that is the same in every session: the
// system tray remembers "Always show" and the like under it.
void WindowsTrayHost::identify(TrayIcon &icon) const
{
    const QString path = executableOf(icon.hwnd);
    QString exe = QFileInfo(path).completeBaseName().toLower();
    // Without a version in the file name ("app-0.7.0-windows-amd64"), or the
    // settings would be lost with every update.
    static const QRegularExpression version(QStringLiteral("(?<=[a-z0-9])[-_ ]+v?\\d+(\\.\\d+)+.*$"));
    exe.remove(version);
    const bool isExplorer = exe == QLatin1String("explorer");

    // Explorer's description ("Windows Explorer") says nothing about the
    // icon, its tip does.
    if (!isExplorer && !path.isEmpty()) {
        icon.appName = fileDescription(path);
        if (icon.appName.isEmpty()) {
            icon.appName = QFileInfo(path).completeBaseName();
        }
        // Some descriptions are only a file name ("Microsoft.CmdPal.UI");
        // the tip is the better name then.
        static const QRegularExpression fileName(QStringLiteral("^\\S*[._-]\\S*$"));
        const QString tipLine = icon.tip.section(QLatin1Char('\n'), 0, 0).trimmed();
        if (!tipLine.isEmpty() && fileName.match(icon.appName).hasMatch()) {
            icon.appName = tipLine;
        }
    }
    icon.program = path;

    QString id = QStringLiteral("windows-tray-") + (exe.isEmpty() ? QStringLiteral("unknown") : exe);
    if ((isExplorer || exe.isEmpty()) && !isNullGuid(icon.guid)) {
        id += QLatin1Char('-') + guidToString(icon.guid).toLower();
    }
    static const QRegularExpression unsafe(QStringLiteral("[^a-z0-9._-]+"));
    id.replace(unsafe, QStringLiteral("_"));

    // Second icon of the same program.
    const auto taken = [this](const QString &candidate) {
        return std::any_of(m_icons.begin(), m_icons.end(), [&](const auto &other) {
            return other->itemId == candidate;
        });
    };
    QString candidate = id;
    for (int n = 2; taken(candidate); ++n) {
        candidate = id + QLatin1Char('-') + QString::number(n);
    }
    icon.itemId = candidate;
}

void WindowsTrayHost::removeIcon(TrayIcon *icon)
{
    if (icon->bridge) {
        icon->bridge->retire();
    }
    m_icons.erase(std::remove_if(m_icons.begin(),
                                 m_icons.end(),
                                 [icon](const auto &entry) {
                                     return entry.get() == icon;
                                 }),
                  m_icons.end());
}

// Apps that crash or get killed never delete their icon.
void WindowsTrayHost::removeDeadIcons()
{
    std::vector<TrayIcon *> dead;
    for (const auto &icon : m_icons) {
        if (icon->hwndSeen && !IsWindow(icon->hwnd)) {
            dead.push_back(icon.get());
        }
    }
    for (TrayIcon *icon : dead) {
        logLine(QStringLiteral("remove %1, its window is gone").arg(icon->itemId));
        removeIcon(icon);
    }
}

void WindowsTrayHost::scheduleSync()
{
    if (!m_syncTimer.isActive()) {
        m_syncTimer.start();
    }
}

void WindowsTrayHost::syncBridges()
{
    // By pointer: publishing talks to the bus and may let new icons in.
    std::vector<TrayIcon *> icons;
    for (const auto &icon : m_icons) {
        icons.push_back(icon.get());
    }
    const auto stillThere = [this](TrayIcon *icon) {
        return std::any_of(m_icons.begin(), m_icons.end(), [icon](const auto &entry) {
            return entry.get() == icon;
        });
    };

    for (TrayIcon *icon : icons) {
        if (!stillThere(icon)) {
            continue;
        }
        if (icon->hidden) {
            if (icon->bridge) {
                icon->bridge->retire();
                icon->bridge = nullptr;
            }
            continue;
        }

        const bool isNew = !icon->bridge;
        auto *bridge = isNew ? new Snibridge(icon->itemId, this) : icon->bridge;
        const QString tipLine = icon->tip.section(QLatin1Char('\n'), 0, 0).trimmed();
        bridge->setTitle(!icon->appName.isEmpty() ? icon->appName : !tipLine.isEmpty() ? tipLine : icon->itemId);
        bridge->setToolTip(icon->tip);
        if (icon->image.isNull() && icon->programImage.isNull()) {
            icon->programImage = programIcon(icon->program);
        }
        bridge->setIcon(icon->image.isNull() ? icon->programImage : icon->image);
        if (!isNew) {
            continue;
        }

        const auto connectClick = [this, icon, bridge](void (Snibridge::*signal)(), Button button) {
            connect(bridge, signal, this, [this, icon, button] {
                click(icon, button);
            });
        };
        connectClick(&Snibridge::activateRequested, Button::Left);
        connectClick(&Snibridge::secondaryActivateRequested, Button::Middle);
        connectClick(&Snibridge::contextMenuRequested, Button::Right);
        icon->bridge = bridge;
        if (!bridge->publish()) {
            logLine(QStringLiteral("could not publish %1 on D-Bus").arg(icon->itemId));
        }
    }
}

// Shell_NotifyIconGetRect: apps place their own flyouts by it. We know where
// the icon is once it was clicked; before that Explorer answers.
LRESULT WindowsTrayHost::handleGetRect(const TrayIconIdentifier &identifier) const
{
    const TrayIcon *icon = findIcon(toHwnd(identifier.hWnd), identifier.uID, identifier.guidItem);
    // Some apps drop a click when this question fails, so leave a trace.
    if (!icon) {
        logLine(QStringLiteral("position of an unknown icon asked: window %1, id %2").arg(hex(toHwnd(identifier.hWnd))).arg(identifier.uID));
        return 0;
    }
    if (GetTickCount64() - icon->lastClick < 1000 && identifier.message == 1) {
        logLine(QStringLiteral("%1 asks for its position").arg(icon->itemId));
    }
    if (IsRectEmpty(&icon->rect)) {
        return 0;
    }
    if (identifier.message == 1) {
        return MAKELRESULT(icon->rect.left, icon->rect.top);
    }
    if (identifier.message == 2) {
        return MAKELRESULT(icon->rect.right, icon->rect.bottom);
    }
    return 0;
}

// Plays the messages Explorer sends for a click. The right to come to the
// foreground is granted by plasmashell, which received the actual click
// (plasma-workspace 0027).
void WindowsTrayHost::click(TrayIcon *icon, Button button)
{
    // Windows Security never repeats its callback for a second tray, so all
    // we can do is open what its icon opens.
    if (!icon->callbackMessage && icon->itemId == QLatin1String("windows-tray-securityhealthsystray")) {
        logLine(QStringLiteral("opening Windows Security"));
        ShellExecuteW(nullptr, L"open", L"windowsdefender:", nullptr, nullptr, SW_SHOWNORMAL);
        return;
    }
    if (!IsWindow(icon->hwnd) || !icon->callbackMessage) {
        logLine(QStringLiteral("click on %1 ignored: window %2, callback %3").arg(icon->itemId, hex(icon->hwnd), hex(quint64(icon->callbackMessage))));
        return;
    }

    POINT pos{};
    GetCursorPos(&pos);
    const int half = GetSystemMetrics(SM_CXSMICON) / 2;
    icon->rect = {pos.x - half, pos.y - half, pos.x + half, pos.y + half};

    // Not SendMessage: apps run their context menu inside the callback, and
    // that would block every other icon until the menu closes.
    const auto send = [icon, pos](UINT event) {
        WPARAM wp = icon->uID;
        LPARAM lp = LPARAM(event);
        if (icon->version >= 4) {
            wp = MAKEWPARAM(WORD(pos.x), WORD(pos.y));
            lp = MAKELPARAM(WORD(event), WORD(icon->uID));
        }
        if (!SendNotifyMessageW(icon->hwnd, icon->callbackMessage, wp, lp)) {
            logLine(QStringLiteral("message to %1 failed, error %2").arg(icon->itemId).arg(GetLastError()));
        }
    };
    // Explorer sends the extra select/context menu events from version 3 on,
    // although they are documented for version 4.
    const bool extended = icon->version >= 3;

    logLine(QStringLiteral("%1 click on %2 at %3,%4 version %5")
                .arg(button == Button::Left       ? QStringLiteral("left")
                         : button == Button::Right ? QStringLiteral("right")
                                                   : QStringLiteral("middle"),
                     icon->itemId)
                .arg(pos.x)
                .arg(pos.y)
                .arg(icon->version));

    icon->lastClick = GetTickCount64();
    // What the click led to, for apps that seem to ignore it.
    QTimer::singleShot(700, this, [app = icon->hwnd, id = icon->itemId] {
        const HWND foreground = GetForegroundWindow();
        DWORD appPid = 0;
        DWORD foregroundPid = 0;
        GetWindowThreadProcessId(app, &appPid);
        GetWindowThreadProcessId(foreground, &foregroundPid);
        logLine(QStringLiteral("after the click on %1: its app is %2 in front (window %3, visible %4)")
                    .arg(id, appPid == foregroundPid ? QStringLiteral("now") : QStringLiteral("not"), hex(foreground))
                    .arg(IsWindowVisible(foreground) ? 1 : 0));
    });

    send(WM_MOUSEMOVE);
    switch (button) {
    case Button::Left: {
        const ULONGLONG now = GetTickCount64();
        const bool isDouble = now - icon->lastLeftClick <= GetDoubleClickTime();
        icon->lastLeftClick = isDouble ? 0 : now;
        send(isDouble ? WM_LBUTTONDBLCLK : WM_LBUTTONDOWN);
        send(WM_LBUTTONUP);
        if (extended && !isDouble) {
            send(NIN_SELECT);
        }
        break;
    }
    case Button::Middle:
        send(WM_MBUTTONDOWN);
        send(WM_MBUTTONUP);
        break;
    case Button::Right:
        send(WM_RBUTTONDOWN);
        send(WM_RBUTTONUP);
        if (extended) {
            send(WM_CONTEXTMENU);
        }
        break;
    }
}
