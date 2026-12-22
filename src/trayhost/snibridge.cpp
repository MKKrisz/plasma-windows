/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

#include "snibridge.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QTimer>
#include <QtEndian>

namespace
{
constexpr int MaxIconSize = 64;

QString nextServiceName()
{
    static int counter = 0;
    return QStringLiteral("org.kde.StatusNotifierItem-%1-%2").arg(QCoreApplication::applicationPid()).arg(++counter);
}

QString objectPath()
{
    return QStringLiteral("/StatusNotifierItem");
}

DBusImageStruct toDBusImage(const QImage &icon)
{
    QImage image = icon;
    if (image.width() > MaxIconSize || image.height() > MaxIconSize) {
        image = image.scaled(MaxIconSize, MaxIconSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    }
    image = image.convertToFormat(QImage::Format_ARGB32);

    DBusImageStruct result;
    result.width = image.width();
    result.height = image.height();
    result.data.resize(qsizetype(image.width()) * image.height() * 4);
    auto *dst = reinterpret_cast<uchar *>(result.data.data());
    for (int y = 0; y < image.height(); ++y) {
        const auto *line = reinterpret_cast<const quint32 *>(image.constScanLine(y));
        for (int x = 0; x < image.width(); ++x, dst += 4) {
            qToBigEndian<quint32>(line[x], dst);
        }
    }
    return result;
}
} // namespace

QDBusArgument &operator<<(QDBusArgument &arg, const DBusImageStruct &img)
{
    arg.beginStructure();
    arg << img.width << img.height << img.data;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, DBusImageStruct &img)
{
    arg.beginStructure();
    arg >> img.width >> img.height >> img.data;
    arg.endStructure();
    return arg;
}

QDBusArgument &operator<<(QDBusArgument &arg, const DBusToolTipStruct &tip)
{
    arg.beginStructure();
    arg << tip.icon << tip.image << tip.title << tip.subTitle;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, DBusToolTipStruct &tip)
{
    arg.beginStructure();
    arg >> tip.icon >> tip.image >> tip.title >> tip.subTitle;
    arg.endStructure();
    return arg;
}

Snibridge::Snibridge(const QString &id, QObject *parent)
    : QObject(parent)
    , m_id(id)
    , m_serviceName(nextServiceName())
{
    qDBusRegisterMetaType<DBusImageStruct>();
    qDBusRegisterMetaType<QList<DBusImageStruct>>();
    qDBusRegisterMetaType<DBusToolTipStruct>();
    new StatusNotifierItemAdaptor(this);
}

Snibridge::~Snibridge()
{
    if (m_published) {
        QDBusConnection::disconnectFromBus(m_serviceName);
    }
}

bool Snibridge::publish()
{
    QDBusConnection bus = QDBusConnection::connectToBus(QDBusConnection::SessionBus, m_serviceName);
    m_published = true;
    // Object before name: whoever sees the name may ask for it right away.
    if (!bus.isConnected() || !bus.registerObject(objectPath(), this, QDBusConnection::ExportAdaptors) || !bus.registerService(m_serviceName)) {
        return false;
    }
    registerWithWatcher();
    return true;
}

void Snibridge::retire()
{
    disconnect();
    if (m_published) {
        QDBusConnection bus(m_serviceName);
        bus.unregisterObject(objectPath());
        bus.unregisterService(m_serviceName);
    }
    // Calls already on their way in are delivered through this object.
    QTimer::singleShot(2000, this, &QObject::deleteLater);
}

void Snibridge::registerWithWatcher()
{
    QDBusMessage message = QDBusMessage::createMethodCall(QStringLiteral("org.kde.StatusNotifierWatcher"),
                                                          QStringLiteral("/StatusNotifierWatcher"),
                                                          QStringLiteral("org.kde.StatusNotifierWatcher"),
                                                          QStringLiteral("RegisterStatusNotifierItem"));
    message << m_serviceName;
    QDBusConnection(m_serviceName).send(message);
}

void Snibridge::setTitle(const QString &title)
{
    if (m_title != title) {
        m_title = title;
        Q_EMIT titleChanged();
    }
}

void Snibridge::setToolTip(const QString &toolTip)
{
    if (m_toolTip != toolTip) {
        m_toolTip = toolTip;
        Q_EMIT toolTipChanged();
    }
}

void Snibridge::setIcon(const QImage &icon)
{
    // Apps often send the same picture again (e.g. with every tip change).
    if (m_icon == icon) {
        return;
    }
    m_icon = icon;
    m_pixmap.clear();
    if (!icon.isNull()) {
        m_pixmap.append(toDBusImage(icon));
    }
    Q_EMIT iconChanged();
}

StatusNotifierItemAdaptor::StatusNotifierItemAdaptor(Snibridge *item)
    : QDBusAbstractAdaptor(item)
    , m_item(item)
{
    connect(item, &Snibridge::titleChanged, this, &StatusNotifierItemAdaptor::NewTitle);
    connect(item, &Snibridge::iconChanged, this, &StatusNotifierItemAdaptor::NewIcon);
    connect(item, &Snibridge::toolTipChanged, this, &StatusNotifierItemAdaptor::NewToolTip);
}

DBusToolTipStruct StatusNotifierItemAdaptor::toolTip() const
{
    // First line as the bold heading, the rest below it.
    const QString text = m_item->toolTip().trimmed();
    const qsizetype newline = text.indexOf(QLatin1Char('\n'));
    DBusToolTipStruct tip;
    tip.title = (newline < 0 ? text : text.left(newline)).trimmed();
    if (newline >= 0) {
        tip.subTitle = text.mid(newline + 1).trimmed();
    }
    if (tip.title.isEmpty()) {
        tip.title = m_item->title();
    }
    return tip;
}

// The coordinates are ignored: Plasma sends 0,0 on Windows, and the host
// takes the mouse position itself.
void StatusNotifierItemAdaptor::Activate(int x, int y)
{
    Q_UNUSED(x)
    Q_UNUSED(y)
    Q_EMIT m_item->activateRequested();
}

void StatusNotifierItemAdaptor::SecondaryActivate(int x, int y)
{
    Q_UNUSED(x)
    Q_UNUSED(y)
    Q_EMIT m_item->secondaryActivateRequested();
}

void StatusNotifierItemAdaptor::ContextMenu(int x, int y)
{
    Q_UNUSED(x)
    Q_UNUSED(y)
    Q_EMIT m_item->contextMenuRequested();
}

void StatusNotifierItemAdaptor::Scroll(int delta, const QString &orientation)
{
    // Windows tray icons get no wheel events.
    Q_UNUSED(delta)
    Q_UNUSED(orientation)
}
