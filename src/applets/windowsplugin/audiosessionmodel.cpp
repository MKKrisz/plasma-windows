/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "audiosessionmodel.h"

#include "audioutil.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QImage>
#include <QStandardPaths>
#include <QStringList>

#include <audiopolicy.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <winver.h>

#include <iterator>
#include <memory>
#include <utility>

namespace
{
QString processPath(unsigned long pid)
{
    QString path;
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (process) {
        wchar_t buffer[MAX_PATH * 2];
        DWORD size = DWORD(std::size(buffer));
        if (QueryFullProcessImageNameW(process, 0, buffer, &size)) {
            path = QString::fromWCharArray(buffer, int(size));
        }
        CloseHandle(process);
    }
    return path;
}

// The FileDescription from the exe's version resource ("Mozilla Firefox").
QString fileDescription(const QString &path)
{
    const std::wstring wpath = path.toStdWString();
    DWORD handle = 0;
    const DWORD size = GetFileVersionInfoSizeW(wpath.c_str(), &handle);
    if (size == 0) {
        return {};
    }
    std::unique_ptr<char[]> data(new char[size]);
    if (!GetFileVersionInfoW(wpath.c_str(), 0, size, data.get())) {
        return {};
    }
    struct Translation {
        WORD language;
        WORD codePage;
    } *translations = nullptr;
    UINT length = 0;
    if (!VerQueryValueW(data.get(), L"\\VarFileInfo\\Translation", reinterpret_cast<void **>(&translations), &length) || length < sizeof(Translation)) {
        return {};
    }
    wchar_t key[64];
    swprintf_s(key, L"\\StringFileInfo\\%04x%04x\\FileDescription", translations[0].language, translations[0].codePage);
    wchar_t *value = nullptr;
    if (!VerQueryValueW(data.get(), key, reinterpret_cast<void **>(&value), &length) || length == 0 || !value) {
        return {};
    }
    return QString::fromWCharArray(value).trimmed();
}

// Shell icon of the exe, cached as PNG so QML can show it by path:
// %LOCALAPPDATA%\plasma\audio-icons\<md5 of path>.png
// Extracted natively (SHDefExtractIcon / SHGetFileInfo -> QImage::fromHICON):
// QFileIconProvider gave empty pixmaps inside plasmashell.
QString cachedExeIcon(const QString &path)
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/plasma/audio-icons");
    const QString hash = QString::fromLatin1(QCryptographicHash::hash(path.toLower().toUtf8(), QCryptographicHash::Md5).toHex());
    const QString file = dir + QLatin1Char('/') + hash + QStringLiteral(".png");
    if (QFileInfo(file).size() > 0) {
        return file; // plain path: Kirigami.Icon turns file:///C:/x into "/C:/x"
    }
    QDir().mkpath(dir);

    const std::wstring wpath = QDir::toNativeSeparators(path).toStdWString();
    HICON icon = nullptr;
    // 64 px from the exe's first icon resource.
    if (FAILED(SHDefExtractIconW(wpath.c_str(), 0, 0, &icon, nullptr, MAKELONG(64, 16))) || !icon) {
        icon = nullptr;
        SHFILEINFOW info{};
        if (SHGetFileInfoW(wpath.c_str(), 0, &info, sizeof(info), SHGFI_ICON | SHGFI_LARGEICON) && info.hIcon) {
            icon = info.hIcon;
        }
    }
    if (!icon) {
        qWarning("plasma-windows audio: no icon for %ls", wpath.c_str());
        return {};
    }
    const QImage image = QImage::fromHICON(icon);
    DestroyIcon(icon);
    if (image.isNull() || !image.save(file, "PNG")) {
        qWarning("plasma-windows audio: could not save icon %ls", reinterpret_cast<const wchar_t *>(file.utf16()));
        return {};
    }
    return file; // plain path: Kirigami.Icon turns file:///C:/x into "/C:/x"
}

// "@%SystemRoot%\System32\AudioSrv.Dll,-202" style names.
QString resolveIndirect(const QString &name)
{
    if (!name.startsWith(QLatin1Char('@'))) {
        return name;
    }
    wchar_t buffer[512];
    const std::wstring source = name.toStdWString();
    if (SUCCEEDED(SHLoadIndirectString(source.c_str(), buffer, UINT(std::size(buffer)), nullptr))) {
        return QString::fromWCharArray(buffer);
    }
    return {};
}
}

AudioSessionModel::AudioSessionModel(QObject *parent)
    : QAbstractListModel(parent)
{
    m_comInitialized = SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED));
    CoCreateInstance(__uuidof(MMDeviceEnumerator),
                     nullptr,
                     CLSCTX_ALL,
                     __uuidof(IMMDeviceEnumerator),
                     reinterpret_cast<void **>(&m_enumerator));

    connect(&m_timer, &QTimer::timeout, this, &AudioSessionModel::reload);
    m_timer.start(500);
    reload();
}

AudioSessionModel::~AudioSessionModel()
{
    m_timer.stop();
    for (Session &s : m_sessions) {
        releaseSession(s);
    }
    m_sessions.clear();
    AudioUtil::release(m_manager);
    AudioUtil::release(m_enumerator);
    if (m_comInitialized) {
        CoUninitialize();
    }
}

void AudioSessionModel::releaseSession(Session &s)
{
    AudioUtil::release(s.volume);
    AudioUtil::release(s.control);
}

bool AudioSessionModel::ensureManager()
{
    if (!m_enumerator) {
        return false;
    }
    IMMDevice *device = nullptr;
    if (FAILED(m_enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device)) || !device) {
        AudioUtil::release(m_manager);
        m_deviceId.clear();
        return false;
    }
    const QString id = AudioUtil::deviceId(device);
    if (!m_manager || id != m_deviceId) {
        AudioUtil::release(m_manager);
        m_deviceId = id;
        if (FAILED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr, reinterpret_cast<void **>(&m_manager)))) {
            m_manager = nullptr;
        }
    }
    device->Release();
    return m_manager != nullptr;
}

AudioSessionModel::AppInfo AudioSessionModel::appInfo(unsigned long pid)
{
    auto it = m_appCache.constFind(pid);
    if (it != m_appCache.constEnd()) {
        return *it;
    }
    AppInfo info;
    const QString path = processPath(pid);
    if (!path.isEmpty()) {
        info.name = fileDescription(path);
        if (info.name.isEmpty()) {
            info.name = QFileInfo(path).completeBaseName();
        }
        info.icon = cachedExeIcon(path);
    }
    if (info.icon.isEmpty()) {
        info.icon = QStringLiteral("application-x-executable");
    }
    m_appCache.insert(pid, info);
    return info;
}

void AudioSessionModel::reload()
{
    QList<Session> fresh;

    if (ensureManager()) {
        IAudioSessionEnumerator *sessions = nullptr;
        if (SUCCEEDED(m_manager->GetSessionEnumerator(&sessions)) && sessions) {
            int count = 0;
            sessions->GetCount(&count);
            for (int i = 0; i < count; ++i) {
                IAudioSessionControl *base = nullptr;
                if (FAILED(sessions->GetSession(i, &base)) || !base) {
                    continue;
                }
                Session s;
                base->QueryInterface(__uuidof(IAudioSessionControl2), reinterpret_cast<void **>(&s.control));
                base->Release();
                if (!s.control) {
                    continue;
                }

                AudioSessionState state = AudioSessionStateInactive;
                s.control->GetState(&state);
                if (state == AudioSessionStateExpired) {
                    releaseSession(s);
                    continue;
                }
                s.active = state == AudioSessionStateActive;
                s.systemSounds = s.control->IsSystemSoundsSession() == S_OK;

                DWORD pid = 0;
                s.control->GetProcessId(&pid);
                s.pid = pid;
                if (!s.systemSounds && pid == 0) {
                    releaseSession(s);
                    continue;
                }

                LPWSTR raw = nullptr;
                if (SUCCEEDED(s.control->GetSessionInstanceIdentifier(&raw)) && raw) {
                    s.key = QString::fromWCharArray(raw);
                    CoTaskMemFree(raw);
                }

                s.control->QueryInterface(__uuidof(ISimpleAudioVolume), reinterpret_cast<void **>(&s.volume));
                if (s.volume) {
                    float level = 0.0f;
                    BOOL mute = FALSE;
                    if (SUCCEEDED(s.volume->GetMasterVolume(&level))) {
                        s.level = qBound<qreal>(0.0, level, 1.0);
                    }
                    if (SUCCEEDED(s.volume->GetMute(&mute))) {
                        s.muted = mute != FALSE;
                    }
                }
                fresh << s;
            }
            sessions->Release();
        }
    }

    QStringList freshKeys;
    for (const Session &s : std::as_const(fresh)) {
        freshKeys << s.key;
    }
    QStringList currentKeys;
    for (const Session &s : std::as_const(m_sessions)) {
        currentKeys << s.key;
    }

    if (freshKeys != currentKeys) {
        const int oldCount = m_sessions.size();
        beginResetModel();
        for (Session &s : m_sessions) {
            releaseSession(s);
        }
        m_sessions = fresh;
        for (Session &s : m_sessions) {
            if (s.systemSounds) {
                s.icon = QStringLiteral("preferences-desktop-sound");
            } else {
                QString displayName;
                LPWSTR raw = nullptr;
                if (SUCCEEDED(s.control->GetDisplayName(&raw)) && raw) {
                    displayName = resolveIndirect(QString::fromWCharArray(raw));
                    CoTaskMemFree(raw);
                }
                const AppInfo info = appInfo(s.pid);
                s.name = displayName.isEmpty() ? info.name : displayName;
                s.icon = info.icon;
            }
        }
        endResetModel();
        if (oldCount != m_sessions.size()) {
            Q_EMIT countChanged();
        }
        // Forget processes that are gone.
        if (m_appCache.size() > 64) {
            m_appCache.clear();
        }
        return;
    }

    // Same sessions: take over the fresh COM pointers and report changes.
    for (int i = 0; i < m_sessions.size(); ++i) {
        Session &cur = m_sessions[i];
        Session &now = fresh[i];
        QList<int> roles;
        if (qAbs(cur.level - now.level) > 0.001) {
            roles << VolumeRole << PercentRole;
        }
        if (cur.muted != now.muted) {
            roles << MutedRole;
        }
        if (cur.active != now.active) {
            roles << ActiveRole;
        }
        releaseSession(cur);
        cur.control = std::exchange(now.control, nullptr);
        cur.volume = std::exchange(now.volume, nullptr);
        cur.level = now.level;
        cur.muted = now.muted;
        cur.active = now.active;
        if (!roles.isEmpty()) {
            Q_EMIT dataChanged(index(i), index(i), roles);
        }
    }
}

int AudioSessionModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_sessions.size();
}

QVariant AudioSessionModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_sessions.size()) {
        return {};
    }
    const Session &s = m_sessions.at(index.row());
    switch (role) {
    case Qt::DisplayRole:
    case NameRole:
        return s.name;
    case IconRole:
        return s.icon;
    case VolumeRole:
        return s.level;
    case PercentRole:
        return qRound(s.level * 100.0);
    case MutedRole:
        return s.muted;
    case ActiveRole:
        return s.active;
    case IsSystemSoundsRole:
        return s.systemSounds;
    }
    return {};
}

QHash<int, QByteArray> AudioSessionModel::roleNames() const
{
    return {
        {NameRole, "Name"},
        {IconRole, "IconSource"},
        {VolumeRole, "Volume"},
        {PercentRole, "Percent"},
        {MutedRole, "Muted"},
        {ActiveRole, "Active"},
        {IsSystemSoundsRole, "IsSystemSounds"},
    };
}

void AudioSessionModel::setVolume(int row, qreal volume)
{
    if (row < 0 || row >= m_sessions.size() || !m_sessions.at(row).volume) {
        return;
    }
    Session &s = m_sessions[row];
    volume = qBound<qreal>(0.0, volume, 1.0);
    s.volume->SetMasterVolume(static_cast<float>(volume), nullptr);
    s.level = volume;
    QList<int> roles{VolumeRole, PercentRole};
    if (s.muted && volume > 0.0) {
        s.volume->SetMute(FALSE, nullptr);
        s.muted = false;
        roles << MutedRole;
    }
    Q_EMIT dataChanged(index(row), index(row), roles);
}

void AudioSessionModel::setMuted(int row, bool muted)
{
    if (row < 0 || row >= m_sessions.size() || !m_sessions.at(row).volume) {
        return;
    }
    Session &s = m_sessions[row];
    s.volume->SetMute(muted ? TRUE : FALSE, nullptr);
    s.muted = muted;
    Q_EMIT dataChanged(index(row), index(row), {MutedRole});
}

#include "moc_audiosessionmodel.cpp"
