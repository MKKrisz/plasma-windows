/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QAbstractListModel>
#include <QHash>
#include <QList>
#include <QTimer>
#include <qqmlregistration.h>

struct IMMDeviceEnumerator;
struct IAudioSessionManager2;
struct IAudioSessionControl2;
struct ISimpleAudioVolume;

/*
 * Per-application volume (the Windows Volume Mixer) on the default playback
 * device, like plasma-pa's "Applications" tab. Polled every 500 ms.
 */
class AudioSessionModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Roles {
        NameRole = Qt::UserRole + 1,
        IconRole, // icon name or absolute path of a cached PNG
        VolumeRole,
        PercentRole,
        MutedRole,
        ActiveRole, // currently playing
        IsSystemSoundsRole,
    };
    Q_ENUM(Roles)

    explicit AudioSessionModel(QObject *parent = nullptr);
    ~AudioSessionModel() override;

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE void setVolume(int row, qreal volume);
    Q_INVOKABLE void setMuted(int row, bool muted);

Q_SIGNALS:
    void countChanged();

private:
    struct Session {
        QString key;
        unsigned long pid = 0;
        QString name;
        QString icon;
        bool systemSounds = false;
        IAudioSessionControl2 *control = nullptr;
        ISimpleAudioVolume *volume = nullptr;
        qreal level = 0.0;
        bool muted = false;
        bool active = false;
    };
    struct AppInfo {
        QString name;
        QString icon;
    };

    void reload();
    bool ensureManager();
    AppInfo appInfo(unsigned long pid);
    static void releaseSession(Session &s);

    QTimer m_timer;
    bool m_comInitialized = false;
    IMMDeviceEnumerator *m_enumerator = nullptr;
    IAudioSessionManager2 *m_manager = nullptr;
    QString m_deviceId;
    QList<Session> m_sessions;
    QHash<unsigned long, AppInfo> m_appCache;
};
