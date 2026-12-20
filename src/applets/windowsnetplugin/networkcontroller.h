/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QAbstractListModel>
#include <QElapsedTimer>
#include <QObject>
#include <QString>
#include <QTimer>
#include <qqmlregistration.h>

#include <vector>

struct INetworkListManager;

/*
 * The connection list of the popup: the active wired connection (if any)
 * and the Wi-Fi networks in range (Native Wifi API), sorted like plasma-nm:
 * connected first, then saved ones, then by signal.
 */
class WifiNetworkModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("Owned by NetworkController")
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Roles {
        SsidRole = Qt::UserRole + 1,
        SignalRole,
        SecuredRole,
        ConnectedRole,
        ConnectingRole,
        SavedRole,
        IconNameRole,
        WiredRole,
    };
    Q_ENUM(Roles)

    struct Network {
        QString ssid;
        QString profile; // saved Windows profile, empty if none
        int signal = 0;
        bool secured = false;
        bool connected = false;
        bool connecting = false;
        bool wired = false;
        QString iconName;

        bool operator==(const Network &other) const
        {
            return ssid == other.ssid && profile == other.profile && signal == other.signal && secured == other.secured && connected == other.connected
                && connecting == other.connecting && wired == other.wired && iconName == other.iconName;
        }
    };

    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void setNetworks(std::vector<Network> networks);
    const std::vector<Network> &networks() const { return m_networks; }

Q_SIGNALS:
    void countChanged();

private:
    std::vector<Network> m_networks;
};

/*
 * Network status for the tray: what the computer is connected through,
 * whether it reaches the internet, Wi-Fi details and traffic, and the
 * Wi-Fi switch (Windows.Devices.Radios, shared with Bluetooth via RadioHub).
 */
class NetworkController : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(Connectivity connectivity READ connectivity NOTIFY statusChanged)
    Q_PROPERTY(ConnectionType primaryType READ primaryType NOTIFY statusChanged)

    Q_PROPERTY(bool wiredConnected READ wiredConnected NOTIFY statusChanged)
    Q_PROPERTY(QString wiredName READ wiredName NOTIFY statusChanged)
    Q_PROPERTY(QString wiredIconName READ wiredIconName NOTIFY statusChanged)
    Q_PROPERTY(qint64 wiredDownload READ wiredDownload NOTIFY trafficChanged)
    Q_PROPERTY(qint64 wiredUpload READ wiredUpload NOTIFY trafficChanged)

    Q_PROPERTY(bool wifiAvailable READ wifiAvailable NOTIFY statusChanged)
    Q_PROPERTY(bool wifiEnabled READ wifiEnabled WRITE setWifiEnabled NOTIFY statusChanged)
    Q_PROPERTY(bool wifiHardwareBlocked READ wifiHardwareBlocked NOTIFY statusChanged)
    Q_PROPERTY(bool wifiConnected READ wifiConnected NOTIFY statusChanged)
    Q_PROPERTY(bool wifiConnecting READ wifiConnecting NOTIFY statusChanged)
    Q_PROPERTY(QString wifiSsid READ wifiSsid NOTIFY statusChanged)
    Q_PROPERTY(int wifiSignal READ wifiSignal NOTIFY statusChanged)
    Q_PROPERTY(qint64 wifiDownload READ wifiDownload NOTIFY trafficChanged)
    Q_PROPERTY(qint64 wifiUpload READ wifiUpload NOTIFY trafficChanged)
    // Windows 11 24H2+ hides Wi-Fi names from desktop apps without location access.
    Q_PROPERTY(bool locationDenied READ locationDenied NOTIFY statusChanged)

    Q_PROPERTY(QString iconName READ iconName NOTIFY statusChanged)
    Q_PROPERTY(WifiNetworkModel *networks READ networks CONSTANT)
    // Set while the popup is open: scans and refreshes the list more often.
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    // Search field text; the list only keeps networks whose name contains it.
    Q_PROPERTY(QString filterText READ filterText WRITE setFilterText NOTIFY filterTextChanged)

public:
    enum Connectivity {
        NoConnectivity = 0,
        LocalOnly = 1, // connected, but no internet ("limited")
        Internet = 2,
    };
    Q_ENUM(Connectivity)

    enum ConnectionType {
        NoConnection = 0,
        Wired = 1,
        Wireless = 2,
        OtherConnection = 3, // VPN, mobile broadband, ...
    };
    Q_ENUM(ConnectionType)

    explicit NetworkController(QObject *parent = nullptr);
    ~NetworkController() override;

    Connectivity connectivity() const { return m_connectivity; }
    ConnectionType primaryType() const { return m_primaryType; }
    bool wiredConnected() const { return m_wiredConnected; }
    QString wiredName() const { return m_wiredName; }
    QString wiredIconName() const;
    qint64 wiredDownload() const { return m_wired.download; }
    qint64 wiredUpload() const { return m_wired.upload; }
    bool wifiAvailable() const;
    bool wifiEnabled() const;
    void setWifiEnabled(bool enabled);
    bool wifiHardwareBlocked() const;
    bool wifiConnected() const { return m_wifiConnected; }
    bool wifiConnecting() const { return m_wifiConnecting; }
    QString wifiSsid() const { return m_wifiSsid; }
    int wifiSignal() const { return m_wifiSignal; }
    qint64 wifiDownload() const { return m_wifi.download; }
    qint64 wifiUpload() const { return m_wifi.upload; }
    bool locationDenied() const { return m_locationDenied; }
    QString iconName() const;
    WifiNetworkModel *networks() const { return m_networks; }
    bool active() const { return m_active; }
    void setActive(bool active);
    QString filterText() const { return m_filterText; }
    void setFilterText(const QString &text);

    // Connects with the saved Windows profile; networks without one open
    // the Windows Wi-Fi flyout instead (password entry lives there).
    Q_INVOKABLE void connectToNetwork(const QString &ssid);
    Q_INVOKABLE void disconnectWifi();
    Q_INVOKABLE void scan();
    // "1.2 MiB/s" with KDE's byte size formatting.
    Q_INVOKABLE QString formatSpeed(qint64 bytesPerSecond) const;
    Q_INVOKABLE static QString wifiIconName(int signal, bool secured);

Q_SIGNALS:
    void statusChanged();
    void trafficChanged();
    void activeChanged();
    void filterTextChanged();

private:
    struct Traffic {
        quint64 luid = 0;
        quint64 inOctets = 0;
        quint64 outOctets = 0;
        qint64 download = 0;
        qint64 upload = 0;
    };

    void refresh();
    void refreshAdapters();
    void refreshWifi();
    void refreshNetworkList();
    void updateTraffic(Traffic &traffic, quint64 luid, qint64 elapsedMs);
    void openWlan();

    friend struct WlanCallback;

    QTimer m_timer;
    QTimer m_kickTimer; // coalesces Wi-Fi notifications into one refresh
    QTimer m_listTimer;
    QElapsedTimer m_trafficClock;
    bool m_active = false;
    // Requested Wi-Fi state while Windows is still switching (-1 = none),
    // so the switch does not jump back before the radio has changed.
    int m_pendingWifi = -1;
    QElapsedTimer m_pendingClock;
    QString m_filterText;

    void *m_wlan = nullptr;
    INetworkListManager *m_nlm = nullptr;

    Connectivity m_connectivity = NoConnectivity;
    ConnectionType m_primaryType = NoConnection;
    bool m_wiredConnected = false;
    QString m_wiredName;
    quint64 m_wiredLuid = 0;
    quint64 m_wifiLuid = 0;
    bool m_wifiInterface = false;
    bool m_wifiConnected = false;
    bool m_wifiConnecting = false;
    QString m_wifiSsid;
    int m_wifiSignal = 0;
    bool m_wifiSecured = false;
    bool m_locationDenied = false;
    QString m_pendingSsid;
    Traffic m_wired;
    Traffic m_wifi;

    WifiNetworkModel *m_networks = nullptr;
};
