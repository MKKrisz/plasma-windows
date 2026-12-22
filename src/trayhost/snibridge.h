/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

#pragma once

#include <QByteArray>
#include <QDBusAbstractAdaptor>
#include <QDBusArgument>
#include <QDBusObjectPath>
#include <QImage>
#include <QList>
#include <QObject>
#include <QString>

// Element of the IconPixmap property: (iiay), ARGB32 in network byte order.
struct DBusImageStruct
{
    int width = 0;
    int height = 0;
    QByteArray data;
};
Q_DECLARE_METATYPE(DBusImageStruct)

// ToolTip property: (sa(iiay)ss).
struct DBusToolTipStruct
{
    QString icon;
    QList<DBusImageStruct> image;
    QString title;
    QString subTitle;
};
Q_DECLARE_METATYPE(DBusToolTipStruct)

QDBusArgument &operator<<(QDBusArgument &arg, const DBusImageStruct &img);
const QDBusArgument &operator>>(const QDBusArgument &arg, DBusImageStruct &img);
QDBusArgument &operator<<(QDBusArgument &arg, const DBusToolTipStruct &tip);
const QDBusArgument &operator>>(const QDBusArgument &arg, DBusToolTipStruct &tip);

// One Windows tray icon as an org.kde.StatusNotifierItem on its own D-Bus
// connection (the item's object path is fixed, so items cannot share one).
// Knows nothing about Win32: WindowsTrayHost feeds it and handles the clicks.
class Snibridge : public QObject
{
    Q_OBJECT

public:
    // id must stay the same between sessions: the system tray settings
    // ("Always show", ...) are stored under it.
    explicit Snibridge(const QString &id, QObject *parent = nullptr);
    ~Snibridge() override;

    bool publish();
    // Takes the item off the bus and deletes this object a little later.
    void retire();
    // Announces the item to org.kde.StatusNotifierWatcher (kded6). Called
    // again whenever the watcher (re)appears.
    void registerWithWatcher();

    void setTitle(const QString &title);
    void setToolTip(const QString &toolTip);
    void setIcon(const QImage &icon);

    QString id() const { return m_id; }
    QString title() const { return m_title; }
    QString toolTip() const { return m_toolTip; }
    const QList<DBusImageStruct> &iconPixmap() const { return m_pixmap; }

Q_SIGNALS:
    void titleChanged();
    void toolTipChanged();
    void iconChanged();

    void activateRequested();
    void secondaryActivateRequested();
    void contextMenuRequested();

private:
    const QString m_id;
    const QString m_serviceName;
    QString m_title;
    QString m_toolTip;
    QImage m_icon;
    QList<DBusImageStruct> m_pixmap;
    bool m_published = false;
};

class StatusNotifierItemAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.StatusNotifierItem")
    Q_PROPERTY(QString Category READ category)
    Q_PROPERTY(QString Id READ id)
    Q_PROPERTY(QString Title READ title)
    Q_PROPERTY(QString Status READ status)
    Q_PROPERTY(int WindowId READ windowId)
    Q_PROPERTY(QString IconName READ iconName)
    Q_PROPERTY(QList<DBusImageStruct> IconPixmap READ iconPixmap)
    Q_PROPERTY(QString OverlayIconName READ noName)
    Q_PROPERTY(QList<DBusImageStruct> OverlayIconPixmap READ noPixmap)
    Q_PROPERTY(QString AttentionIconName READ noName)
    Q_PROPERTY(QList<DBusImageStruct> AttentionIconPixmap READ noPixmap)
    Q_PROPERTY(DBusToolTipStruct ToolTip READ toolTip)
    Q_PROPERTY(bool ItemIsMenu READ itemIsMenu)
    Q_PROPERTY(QDBusObjectPath Menu READ menu)

public:
    explicit StatusNotifierItemAdaptor(Snibridge *item);

    QString category() const { return QStringLiteral("ApplicationStatus"); }
    QString id() const { return m_item->id(); }
    QString title() const { return m_item->title(); }
    // Passive = behind the system tray's arrow unless the user picks
    // "Always show" for it, like the Windows overflow menu.
    QString status() const { return QStringLiteral("Passive"); }
    int windowId() const { return 0; }
    // Themed stand-in for icons that come without a picture.
    QString iconName() const { return m_item->iconPixmap().isEmpty() ? QStringLiteral("application-x-executable") : QString(); }
    QList<DBusImageStruct> iconPixmap() const { return m_item->iconPixmap(); }
    QString noName() const { return QString(); }
    QList<DBusImageStruct> noPixmap() const { return {}; }
    DBusToolTipStruct toolTip() const;
    bool itemIsMenu() const { return false; }
    // Special path known to Plasma: there is no D-Bus menu, call
    // ContextMenu() instead (the app shows its own Win32 menu). An empty
    // path would be invalid and hang QtDBus while it builds the reply.
    QDBusObjectPath menu() const { return QDBusObjectPath(QStringLiteral("/NO_DBUSMENU")); }

public Q_SLOTS:
    void Activate(int x, int y);
    void SecondaryActivate(int x, int y);
    void ContextMenu(int x, int y);
    void Scroll(int delta, const QString &orientation);

Q_SIGNALS:
    void NewTitle();
    void NewIcon();
    void NewToolTip();
    void NewStatus(const QString &status);

private:
    Snibridge *const m_item;
};
